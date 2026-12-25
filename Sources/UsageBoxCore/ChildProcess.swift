import Darwin
import Foundation

/// 한 파이프에서 계속 읽어 쌓아 두는 일꾼.
/// 출력이 길어도 자식이 파이프에 막히지 않게 끊임없이 비운다.
///
/// `poll`로 기다리므로, 자식이 띄운 배경 프로세스가 쓰기 끝을 계속 쥐고 있어
/// EOF가 오지 않을 때도 `stop()`으로 스레드를 끝낼 수 있다.
/// 그래야 회차마다 읽기 스레드와 fd가 쌓이지 않는다.
final class FDReader {
    private let fd: Int32
    /// 쌓아 둘 최대 바이트. 넘치면 앞부분만 남기고 버린다(계속 읽기는 한다).
    private let maxBytes: Int
    private let wakeRead: Int32
    private var wakeWrite: Int32        // cond로 보호
    private let cond = NSCondition()
    private var buffer = Data()
    private var atEOF = false
    private var finished = false
    private var overflowed = false

    init(fd: Int32, maxBytes: Int = Int.max) {
        self.fd = fd
        self.maxBytes = maxBytes
        var wake: [Int32] = [-1, -1]
        if pipe(&wake) != 0 { wake = [-1, -1] }
        // 이 파이프는 우리만 쓴다. 혹시라도 자식에게 물려주지 않는다.
        if wake[0] >= 0 { _ = fcntl(wake[0], F_SETFD, FD_CLOEXEC) }
        if wake[1] >= 0 {
            _ = fcntl(wake[1], F_SETFD, FD_CLOEXEC)
            // 읽기 스레드가 EOF로 먼저 끝나 읽는 쪽이 닫힌 뒤에 stop()이 불릴 수 있다.
            // 그때 이 fd에 쓰더라도 SIGPIPE로 앱이 죽지 않고 EPIPE만 받게 한다.
            _ = fcntl(wake[1], F_SETNOSIGPIPE, 1)
        }
        self.wakeRead = wake[0]
        self.wakeWrite = wake[1]

        let t = Thread { [self] in pump() }
        t.stackSize = 512 * 1024
        t.name = "usage-box.fdreader"
        t.start()
    }

    private func pump() {
        let cap = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: cap)
        var sawEOF = false

        var fds = [
            pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
            pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0),
        ]
        let count: nfds_t = wakeRead >= 0 ? 2 : 1

        loop: while true {
            let pr = fds.withUnsafeMutableBufferPointer { buf -> Int32 in
                poll(buf.baseAddress, count, -1)
            }
            if pr < 0 {
                if errno == EINTR { continue }
                break loop
            }
            // 그만 읽으라는 신호가 먼저다.
            if count == 2, fds[1].revents != 0 { break loop }

            if fds[0].revents != 0 {
                // 한 번만 읽고 다시 poll로 돌아간다. read에 머무르면 stop을 못 듣는다.
                let n = chunk.withUnsafeMutableBytes { raw -> Int in
                    Darwin.read(fd, raw.baseAddress, cap)
                }
                if n > 0 {
                    cond.lock()
                    // 상한까지만 쌓는다. 넘어도 파이프는 계속 비워 자식이 막히지 않게 한다.
                    let room = maxBytes - buffer.count
                    if room > 0 { buffer.append(contentsOf: chunk[0..<min(n, room)]) }
                    if n > room { overflowed = true }
                    cond.broadcast()
                    cond.unlock()
                } else if n == 0 {
                    sawEOF = true
                    break loop
                } else if errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK {
                    break loop
                }
            }
        }

        cond.lock()
        if sawEOF { atEOF = true }
        finished = true
        cond.broadcast()
        cond.unlock()
        close(fd)
        if wakeRead >= 0 { close(wakeRead) }
    }

    /// 쓰기 끝이 모두 닫혔나.
    var isAtEOF: Bool {
        cond.lock(); defer { cond.unlock() }
        return atEOF
    }

    /// 상한을 넘겨 버린 바이트가 있나. 한 번 참이면 계속 참이다.
    var didOverflow: Bool {
        cond.lock(); defer { cond.unlock() }
        return overflowed
    }

    /// 파이프가 닫힐 때까지 기다린다. 기한 안에 닫히면 true.
    @discardableResult
    func waitForEOF(deadline: Date) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        while !atEOF && !finished {
            if !cond.wait(until: deadline) { return false }
        }
        return atEOF
    }

    /// 지금까지 쌓인 것을 통째로 가져온다.
    func drain() -> Data {
        cond.lock()
        defer { cond.unlock() }
        let d = buffer
        buffer.removeAll(keepingCapacity: false)
        return d
    }

    /// 줄 하나를 기다렸다 가져온다. 기한이 지나거나 더 나올 게 없으면 nil.
    func readLine(deadline: Date) -> String? {
        cond.lock()
        defer { cond.unlock() }
        while true {
            if let idx = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<idx]
                buffer.removeSubrange(buffer.startIndex...idx)
                return String(decoding: lineData, as: UTF8.self)
            }
            if atEOF || finished {
                if buffer.isEmpty { return nil }
                let rest = buffer
                buffer.removeAll(keepingCapacity: false)
                return String(decoding: rest, as: UTF8.self)
            }
            if !cond.wait(until: deadline) { return nil }
        }
    }

    /// 읽기를 끝내라고 알린다. 몇 번 불러도 안전하다.
    func stop() {
        cond.lock()
        let w = wakeWrite
        wakeWrite = -1
        cond.unlock()
        guard w >= 0 else { return }
        var byte: UInt8 = 1
        _ = Darwin.write(w, &byte, 1)
        close(w)
    }

    /// 읽기 스레드가 끝났나. (EOF거나 `stop()`을 받았다.)
    var isFinished: Bool {
        cond.lock(); defer { cond.unlock() }
        return finished
    }

    /// 읽기 스레드가 완전히 끝날 때까지 기다린다. fd와 스레드가 쌓이지 않게.
    @discardableResult
    func join(deadline: Date) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        while !finished {
            if !cond.wait(until: deadline) { return false }
        }
        return true
    }
}

enum ChildProcessError: Error {
    case notExecutable(String)
    case spawnFailed(Int32)
    case pipeFailed
}

/// 지금 떠 있는 자식들의 pid. **앱이 끝날 때** 남은 것을 정리하려고 들고 있다.
///
/// pid는 거두기(waitpid) 전까지 다른 프로세스에 다시 쓰이지 않는다. 그래서 거두는 일과
/// 목록에서 빼는 일을 같은 자물쇠 안에서 하면, 여기 남아 있는 pid는 반드시 그 자식의
/// 것이다(엉뚱한 프로세스에 신호를 보낼 일이 없다).
///
/// 이 자물쇠는 `ChildProcess`의 다른 상태를 건드리지 않는다. 그래서 자식을 가진
/// 작업 스레드가 아닌 곳(앱 종료)에서 불러도 안전하다.
public enum LiveChildren {
    private static let lock = NSLock()
    private static var pids: Set<pid_t> = []

    static func add(_ pid: pid_t) {
        lock.lock(); pids.insert(pid); lock.unlock()
    }

    /// 거두면서 목록에서 뺀다. `WNOHANG`이라 자물쇠를 쥐는 시간은 찰나다.
    static func reap(_ pid: pid_t, status: inout Int32) -> pid_t {
        lock.lock()
        let r = waitpid(pid, &status, WNOHANG)
        if r == pid || r < 0 { pids.remove(pid) }
        lock.unlock()
        return r
    }

    /// 앱이 끝날 때 한 번 부른다. 아직 안 거둔 자식의 **그룹**에 SIGTERM을 보낸다.
    /// 거두지도, 기다리지도 않는다(끝나는 길을 막지 않으려고).
    ///
    /// **신호는 자물쇠를 쥔 채 보낸다.** 풀고 보내면 그 사이 다른 스레드가 자식을 거둬
    /// 번호가 다른 프로세스에 다시 쓰일 수 있다. `kill`은 기다리지 않으므로 금방 끝난다.
    public static func terminateAll() { terminateAll { _ = kill(-$0, SIGTERM) } }

    static func terminateAll(send: (pid_t) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        for pid in pids { send(pid) }
    }

    /// 시험용. 아직 안 거둔 자식 수.
    static var count: Int {
        lock.lock(); defer { lock.unlock() }
        return pids.count
    }
}

/// 자기 프로세스 그룹에서 도는 자식. 시간 초과 때 그룹째 정리한다.
final class ChildProcess {
    /// stdout에 쌓아 둘 최대 바이트. 사용량 응답은 수십 KB를 넘지 않는다.
    static let maxStdoutBytes = 4 * 1024 * 1024

    let pid: pid_t
    let out: FDReader
    let err: FDReader
    private var stdinFD: Int32?
    private var reaped = false
    private var exitStatus: Int32?
    private var readersClosed = false

    /// - Parameter pipeStdin: 참이면 stdin 파이프를 연다. 거짓이면 /dev/null을 물린다.
    /// - Parameter workingDirectory: 자식이 돌 폴더. nil이면 지금 폴더를 그대로 쓴다.
    init(
        executable: String,
        arguments: [String],
        environment: [String: String],
        pipeStdin: Bool,
        workingDirectory: String? = nil
    ) throws {
        guard CollectorEnvironment.isRunnable(executable) else {
            throw ChildProcessError.notExecutable(executable)
        }

        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]
        var inPipe: [Int32] = [-1, -1]
        // 여는 도중 하나라도 실패하면 그때까지 연 것을 모두 닫는다.
        var childStdin: Int32 = -1
        var ready = pipe(&outPipe) == 0 && pipe(&errPipe) == 0
        if ready, pipeStdin {
            ready = pipe(&inPipe) == 0
            childStdin = inPipe[0]
        } else if ready {
            childStdin = open("/dev/null", O_RDONLY)
            ready = childStdin >= 0
        }
        guard ready else {
            for fd in outPipe + errPipe + inPipe where fd >= 0 { close(fd) }
            throw ChildProcessError.pipeFailed
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, childStdin, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        if let workingDirectory {
            posix_spawn_file_actions_addchdir_np(&actions, workingDirectory)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        // SETPGROUP: 자기 자신이 프로세스 그룹 우두머리가 돼 손주까지 한 번에 정리된다.
        // CLOEXEC_DEFAULT: 위에서 dup2로 지정한 것 말고는 **아무 fd도 물려주지 않는다**.
        //   이게 없으면 동시에 띄운 다른 자식의 파이프 쓰기 끝을 물려받아,
        //   짧은 명령이 끝나도 긴 명령이 끝날 때까지 EOF가 오지 않는다.
        // SETSIGDEF: SIGPIPE·SIGTERM·SIGINT·SIGHUP을 자식에게는 늘 기본 동작으로 돌려준다.
        //   «무시»로 둔 신호는 exec를 거쳐도 그대로 물려진다. 앱(이나 시험 틀)이
        //   SIGTERM을 무시하도록 둔 채로 띄우면 자식도 SIGTERM을 무시해, 정리할 때
        //   SIGKILL로 강제로 끊어야 했다(정리할 틈을 주지 못한다).
        // SETSIGMASK: **막아 둔 신호도 exec를 거쳐 물려진다.** 앱이나 시험 틀이 SIGTERM을
        //   막아 둔 채 띄우면 자식이 SIGTERM을 아예 못 받아, 정리할 때 SIGKILL로만
        //   끊겼다. 자식은 늘 빈 마스크로 시작하게 한다.
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
            | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attr, Int16(flags))
        posix_spawnattr_setpgroup(&attr, 0)
        var defaultSignals = sigset_t()
        sigemptyset(&defaultSignals)
        for sig in [SIGPIPE, SIGTERM, SIGINT, SIGHUP] { sigaddset(&defaultSignals, sig) }
        posix_spawnattr_setsigdefault(&attr, &defaultSignals)
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        posix_spawnattr_setsigmask(&attr, &emptyMask)
        defer { posix_spawnattr_destroy(&attr) }

        let argv: [String] = [executable] + arguments
        let envp: [String] = environment.map { "\($0.key)=\($0.value)" }

        var spawnedPID: pid_t = 0
        let rc = Self.withCStrings(argv) { argvPtr in
            Self.withCStrings(envp) { envpPtr in
                posix_spawn(&spawnedPID, executable, &actions, &attr, argvPtr, envpPtr)
            }
        }

        // 부모 쪽에서 자식 몫의 끝을 닫는다.
        close(outPipe[1])
        close(errPipe[1])
        if pipeStdin { close(inPipe[0]) } else { close(childStdin) }

        guard rc == 0 else {
            close(outPipe[0]); close(errPipe[0])
            if pipeStdin { close(inPipe[1]) }
            throw ChildProcessError.spawnFailed(rc)
        }

        if pipeStdin {
            // 자식이 먼저 죽은 뒤 써도 SIGPIPE로 앱이 죽지 않게, 이 fd만 EPIPE를 받게 한다.
            _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)
        }

        self.pid = spawnedPID
        // 앱이 끝날 때 남은 자식을 정리할 수 있게 적어 둔다. 거둘 때 빠진다.
        LiveChildren.add(spawnedPID)
        // stdout에도 상한을 둔다. 잘못 적은 명령이 끝없이 쏟아내도 앱 메모리가
        // 불어나지 않게, 넉넉한 4MB에서 끊고 그 회차를 실패로 친다.
        self.out = FDReader(fd: outPipe[0], maxBytes: Self.maxStdoutBytes)
        // stderr는 파싱에 쓰지 않고 로그인 문구만 본다. 한없이 쌓이지 않게 상한을 둔다.
        self.err = FDReader(fd: errPipe[0], maxBytes: 64 * 1024)
        self.stdinFD = pipeStdin ? inPipe[1] : nil
    }

    private static func withCStrings<R>(_ strings: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer { for p in pointers where p != nil { free(p) } }
        return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
    }

    /// 자식이 이미 죽었으면 조용히 실패한다(EPIPE). 앱은 죽지 않는다.
    @discardableResult
    func write(line: String) -> Bool {
        guard let fd = stdinFD else { return false }
        let data = Array((line + "\n").utf8)
        let total = data.count
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < total {
                let n = Darwin.write(fd, base.advanced(by: offset), total - offset)
                if n > 0 { offset += n }
                else if n < 0 && errno == EINTR { continue }
                else { return false }
            }
            return true
        }
    }

    func closeStdin() {
        if let fd = stdinFD { close(fd); stdinFD = nil }
    }

    /// 한 번만 확인한다. 끝났으면 종료 코드, 아직이면 nil.
    ///
    /// 자식을 가진 **작업 스레드에서만** 부른다(상태에 자물쇠가 없다).
    func pollExit() -> Int32? {
        if let exitStatus { return exitStatus }
        var status: Int32 = 0
        let r = LiveChildren.reap(pid, status: &status)
        if r == pid {
            reaped = true
            exitStatus = Self.exitCode(status)
            return exitStatus
        }
        if r < 0 { reaped = true; exitStatus = -1; return -1 }
        return nil
    }

    /// 기한까지 끝나기를 기다린다. 끝났으면 종료 코드, 아니면 nil.
    func wait(deadline: Date) -> Int32? {
        if let exitStatus { return exitStatus }
        while true {
            if let code = pollExit() { return code }
            if Date() >= deadline { return nil }
            usleep(20_000)
        }
    }

    /// 기한까지 출력을 모은다.
    ///
    /// - 파이프가 모두 닫히면 그게 정상 끝이다.
    /// - **자식은 끝났는데 파이프가 안 닫히는 경우**(자식이 띄운 배경 프로세스가 stdout·stderr를
    ///   쥐고 있을 때)에는 짧은 유예만큼 더 받고 «끝난 것»으로 친다. 시간 초과로 치지 않고,
    ///   그 배경 프로세스도 죽이지 않는다.
    /// - 기한이 지나도 자식이 안 끝나면 그룹째 정리하고 시간 초과로 친다.
    /// - Parameter cancel: 창을 닫거나 그 AI를 꺼서 더는 결과가 필요 없을 때 쓰는 손잡이.
    func collect(deadline: Date, grace: TimeInterval = 0.3, cancel: CommandCancel? = nil) -> CommandOutcome {
        var exitedAt: Date?
        var code: Int32?

        while true {
            // **읽을 거리(stdout)가** 상한을 넘었다. 더 기다릴 것 없이 끝내고 실패로 친다.
            // stderr는 파싱에 쓰지 않으므로 상한을 넘겨도 실패가 아니다. 앞부분만 남기고
            // 나머지는 버리며 계속 읽는다(경고를 쏟는 정상 명령이 실패가 되지 않게).
            if out.didOverflow {
                terminateGroup()
                return CommandOutcome(exitCode: nil, timedOut: false, overflowed: true,
                                      stdout: out.drain(), stderr: err.drain())
            }
            // 더는 필요 없다고 알려 왔다. 그룹째 끝낸다.
            if cancel?.isCancelled == true {
                terminateGroup()
                return CommandOutcome(exitCode: nil, timedOut: false, cancelled: true,
                                      stdout: out.drain(), stderr: err.drain())
            }
            if out.isAtEOF && err.isAtEOF {
                if let c = code ?? wait(deadline: Date().addingTimeInterval(2.0)) {
                    return CommandOutcome(exitCode: c, timedOut: false, stdout: out.drain(), stderr: err.drain())
                }
                // **파이프는 닫혔는데 자식이 안 끝났다.** 그냥 두면 고아나 좀비로 남으므로
                // 그룹째 끝내고 거둔다. (자식이 **정상 종료한 뒤** 남는 배경 서비스는
                // 파이프를 쥐고 있어 이 길로 오지 않는다. grok의 것은 그대로 둔다.)
                terminateGroup()
                return CommandOutcome(exitCode: nil, timedOut: false, stdout: out.drain(), stderr: err.drain())
            }
            if exitedAt == nil, let c = pollExit() {
                code = c
                exitedAt = Date()
            }
            let now = Date()
            if let exitedAt, now.timeIntervalSince(exitedAt) >= grace {
                return CommandOutcome(exitCode: code, timedOut: false, stdout: out.drain(), stderr: err.drain())
            }
            if now >= deadline {
                terminateGroup()
                return CommandOutcome(exitCode: nil, timedOut: true, stdout: out.drain(), stderr: err.drain())
            }
            usleep(10_000)
        }
    }

    /// 아직 살아 있으면 그룹째 끝내고 거둔다. 좀비를 남기지 않는다. 몇 번 불러도 안전하다.
    func finishOrTerminate() {
        if pollExit() == nil { terminateGroup() }
    }

    /// 읽기 스레드를 끝내고 fd를 돌려준다. 몇 번 불러도 안전하다.
    func closeReaders() {
        guard !readersClosed else { return }
        readersClosed = true
        out.stop()
        err.stop()
        let deadline = Date().addingTimeInterval(2.0)
        out.join(deadline: deadline)
        err.join(deadline: deadline)
    }

    /// 자식과 그 아래 **그룹 전체**를 끝낸다. 몇 번 불러도 안전하다.
    ///
    /// 시간 초과와 codex 정리에서만 부른다. 자식이 정상 종료한 뒤 남는 배경 서비스
    /// (grok의 것)는 `collect`가 이 길로 오지 않으므로 건드리지 않는다.
    func terminateGroup() {
        closeStdin()
        // 그룹 전체에 보낸다. 우두머리를 이미 거뒀더라도 손주가 남아 있을 수 있다.
        // (그룹에 누가 남아 있는 한 그룹 번호는 다른 데 쓰이지 않는다.)
        if kill(-pid, SIGTERM) != 0, !reaped { kill(pid, SIGTERM) }
        if !reaped { _ = wait(deadline: Date().addingTimeInterval(1.0)) }
        // **우두머리가 먼저 끝났다고 건너뛰지 않는다.** 그래야 그룹에 남은 것까지 끝난다.
        if kill(-pid, 0) == 0 { kill(-pid, SIGKILL) }
        // 기한을 두고 거둔다. 무기한 waitpid는 쓰지 않는다(조회가 영영 멈추지 않게).
        if !reaped { _ = wait(deadline: Date().addingTimeInterval(2.0)) }
        closeReaders()
    }

    private static func exitCode(_ status: Int32) -> Int32 {
        if (status & 0x7F) == 0 { return (status >> 8) & 0xFF }   // WIFEXITED
        return 128 + (status & 0x7F)                              // 시그널로 끝남
    }
}

public struct CommandOutcome: Sendable {
    public var exitCode: Int32?
    public var timedOut: Bool
    /// 출력이 상한을 넘겨 중간에 끊었다.
    public var overflowed: Bool
    /// 결과가 더는 필요 없어 중단했다.
    public var cancelled: Bool
    public var stdout: Data
    public var stderr: Data

    public init(
        exitCode: Int32?,
        timedOut: Bool,
        overflowed: Bool = false,
        cancelled: Bool = false,
        stdout: Data,
        stderr: Data
    ) {
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.overflowed = overflowed
        self.cancelled = cancelled
        self.stdout = stdout
        self.stderr = stderr
    }

    /// 끝까지 제대로 돌았나. 종료 코드 0이 아니면 결과를 믿지 않는다.
    public var succeeded: Bool {
        !timedOut && !overflowed && !cancelled && exitCode == 0
    }
}

/// 돌고 있는 명령에 «더는 필요 없다»고 알리는 표시.
///
/// «다른 AI 추가» 창을 닫거나 시험을 취소할 때, 또는 조회 중인 AI를 끄거나 지울 때 쓴다.
///
/// **이 표시는 자식을 건드리지 않는다.** `cancel()`은 표시만 켜고 바로 돌아오므로
/// 부른 쪽(주로 메인 스레드)이 멈추지 않는다. 끝내기·거두기·닫기는 그 자식을 가진
/// 작업 스레드 하나만 한다 — `collect`의 10ms 되돌이와 codex 대기 루프가 이 표시를 본다.
public final class CommandCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// 더는 결과가 필요 없다고 표시한다. 바로 돌아온다.
    public func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

public enum CommandRunner {
    /// 끝까지 돌려 출력을 받는다. 기한을 넘기면 그룹째 정리하고 timedOut을 켠다.
    ///
    /// - Parameter cancel: 중간에 그만둘 손잡이. 이미 취소됐으면 자식을 띄우지 않는다.
    public static func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval,
        workingDirectory: String? = nil,
        cancel: CommandCancel? = nil
    ) throws -> CommandOutcome {
        if cancel?.isCancelled == true {
            return CommandOutcome(exitCode: nil, timedOut: false, cancelled: true, stdout: Data(), stderr: Data())
        }
        let child = try ChildProcess(
            executable: executable,
            arguments: arguments,
            environment: environment,
            pipeStdin: false,
            workingDirectory: workingDirectory
        )
        defer {
            // 아직 살아 있으면 끝내고 거둔다. 그다음 읽기 스레드와 fd를 돌려준다.
            // 띄운 스레드가 여기까지 혼자 한다. 바깥에서는 아무도 자식을 건드리지 않는다.
            child.finishOrTerminate()
            child.closeReaders()
        }
        return child.collect(deadline: Date().addingTimeInterval(timeout), cancel: cancel)
    }
}
