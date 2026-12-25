import Darwin
import XCTest
@testable import UsageBoxCore

/// 자식 프로세스에서 났던 결함의 회귀 시험: 파이프 상속과 SIGPIPE.
final class ChildProcessRegressionTests: XCTestCase {

    private let env: [String: String] = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": NSHomeDirectory(),
    ]

    private func sh(_ script: String, timeout: TimeInterval = 20) throws -> CommandOutcome {
        try CommandRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", script],
            environment: env,
            timeout: timeout
        )
    }

    // MARK: - 파이프 상속

    /// **파이프를 물려주지 않는지 직접 잰다.**
    ///
    /// 네 가지를 동시에 조회하므로 spawn이 겹친다. 겹치는 사이에 띄운 자식은
    /// 아직 부모가 닫지 않은 **다른 자식의 파이프 쓰기 끝**을 물려받는다.
    /// 그러면 짧은 명령이 끝나도 긴 명령이 끝날 때까지 EOF가 오지 않는다.
    /// POSIX_SPAWN_CLOEXEC_DEFAULT로 dup2한 것 말고는 아무 fd도 물려주지 않게 해서 고쳤다.
    func test동시에띄워도앞자식의파이프를물려받지않는다() throws {
        let 회차 = 6
        let 짧은자식수 = 4
        var EOF늦은회차 = 0

        for _ in 0..<회차 {
            let 출발 = DispatchSemaphore(value: 0)
            let 끝남 = DispatchGroup()
            let 잠금 = NSLock()
            var 늦음 = false

            // 긴 자식 하나
            끝남.enter()
            DispatchQueue.global().async {
                출발.wait()
                let long = try? ChildProcess(
                    executable: "/bin/sh", arguments: ["-c", "sleep 3"],
                    environment: self.env, pipeStdin: false
                )
                // 짧은 자식들이 EOF를 받을 때까지 살려 둔다.
                Thread.sleep(forTimeInterval: 1.5)
                long?.terminateGroup()
                끝남.leave()
            }

            // 짧은 자식 여럿을 같은 순간에
            for _ in 0..<짧은자식수 {
                끝남.enter()
                DispatchQueue.global().async {
                    출발.wait()
                    guard let short = try? ChildProcess(
                        executable: "/bin/sh", arguments: ["-c", "exit 0"],
                        environment: self.env, pipeStdin: false
                    ) else { 끝남.leave(); return }
                    let 받음 = short.out.waitForEOF(deadline: Date().addingTimeInterval(1.2))
                    if !받음 { 잠금.lock(); 늦음 = true; 잠금.unlock() }
                    short.terminateGroup()
                    끝남.leave()
                }
            }

            for _ in 0..<(짧은자식수 + 1) { 출발.signal() }
            끝남.wait()
            if 늦음 { EOF늦은회차 += 1 }
        }

        XCTAssertEqual(EOF늦은회차, 0,
                       "짧은 자식의 파이프가 긴 자식에게 물려진 회차 \(EOF늦은회차)/\(회차)")
    }

    /// 긴 명령이 없을 때도 당연히 빨라야 한다(위 시험의 대조군).
    func test혼자돌면당연히빠르다() throws {
        let 시작 = Date()
        let r = try sh("exit 0", timeout: 20)
        XCTAssertEqual(r.exitCode, 0)
        XCTAssertLessThan(Date().timeIntervalSince(시작), 1.0)
    }

    // MARK: - 자식이 띄운 배경 프로세스가 파이프를 쥐고 있을 때

    /// 자식은 정상 종료했는데 그 자식이 띄운 배경 프로세스가 stdout을 쥐고 있으면
    /// EOF가 오지 않는다. 이때 시간 초과로 치지 말고 받은 출력을 쓰고,
    /// 그 배경 프로세스는 죽이지 않아야 한다(grok이 띄우는 정상 서비스가 이렇다).
    func test배경프로세스가파이프를쥐어도시간초과로치지않는다() throws {
        let 시작 = Date()
        // 배경 sleep은 stdout을 물려받은 채 남고, 셸 자신은 바로 끝난다.
        let r = try sh("sleep 30 & echo $!; exit 0", timeout: 8)
        let 걸린시간 = Date().timeIntervalSince(시작)

        XCTAssertFalse(r.timedOut, "배경 프로세스 때문에 시간 초과가 되면 안 된다")
        XCTAssertEqual(r.exitCode, 0)
        XCTAssertLessThan(걸린시간, 4.0, "유예만 쓰고 바로 끝나야 한다 (\(걸린시간)초)")

        let 글 = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(글.isEmpty, "자식이 끝나기 전에 쓴 출력은 받아야 한다")

        guard let 배경pid = pid_t(글) else {
            return XCTFail("배경 프로세스 번호를 못 읽음: \(글)")
        }
        // 배경 프로세스는 살아 있어야 한다.
        XCTAssertEqual(kill(배경pid, 0), 0, "정상 배경 프로세스를 죽이면 안 된다")

        // 시험이 띄운 것이니 시험이 끝낸다.
        kill(배경pid, SIGKILL)
    }

    /// 진짜로 안 끝나는 자식은 기한이 지나면 시간 초과로 치고 그룹째 정리한다.
    func test진짜로안끝나면시간초과로치고정리한다() throws {
        let 시작 = Date()
        let r = try sh("sleep 30", timeout: 1.0)
        let 걸린시간 = Date().timeIntervalSince(시작)

        XCTAssertTrue(r.timedOut)
        XCTAssertNil(r.exitCode)
        XCTAssertLessThan(걸린시간, 6.0)
    }

    // MARK: - SIGPIPE

    /// 자식이 바로 죽은 뒤 stdin에 써도 앱이 죽으면 안 된다.
    /// 고치기 전에는 SIGPIPE로 앱 전체가 끝났다(종료 코드 141).
    /// 이 시험이 실패하면 시험 프로세스 자체가 죽으므로 바로 드러난다.
    func test죽은자식의stdin에써도앱이죽지않는다() throws {
        let child = try ChildProcess(
            executable: "/bin/sh",
            arguments: ["-c", "exit 0"],
            environment: env,
            pipeStdin: true
        )
        defer { child.terminateGroup() }

        // 자식이 확실히 죽을 때까지 기다린다.
        XCTAssertEqual(child.wait(deadline: Date().addingTimeInterval(5)), 0)
        usleep(200_000)

        // 파이프 버퍼를 넘길 만큼 넉넉히 쓴다. 한 번은 반드시 EPIPE를 만난다.
        var 성공한쓰기 = 0
        for _ in 0..<200 where child.write(line: String(repeating: "x", count: 1024)) {
            성공한쓰기 += 1
        }
        // 여기까지 왔다는 것 자체가 SIGPIPE로 죽지 않았다는 뜻이다.
        XCTAssertLessThan(성공한쓰기, 200, "죽은 자식에게 쓴 것이 모두 성공할 수는 없다")
    }

    /// 앱이 SIGPIPE를 무시해도 그 설정이 자식에게 물려지면 안 된다.
    /// 자식 셸이 자기에게 SIGPIPE를 보냈을 때, 기본 동작이면 죽고(141),
    /// 무시가 물려졌으면 살아서 «살아있음»을 찍는다.
    func testSIGPIPE무시가자식에게물려지지않는다() throws {
        let 이전 = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, 이전) }

        let r = try sh("kill -PIPE $$; echo 살아있음", timeout: 10)
        let 글 = String(decoding: r.stdout, as: UTF8.self)

        XCTAssertFalse(글.contains("살아있음"), "자식이 SIGPIPE 무시를 물려받았다")
        XCTAssertEqual(r.exitCode, 128 + SIGPIPE, "자식은 SIGPIPE 기본 동작으로 끝나야 한다")
    }

    // MARK: - 뒤처리

    /// 여러 번 돌려도 열린 fd와 스레드가 쌓이지 않아야 한다.
    /// 배경 프로세스가 파이프를 쥔 경우에도 읽기 스레드를 제대로 끝내야 한다.
    func test여러번돌려도fd와스레드가쌓이지않는다() throws {
        // 준비 운동(첫 회차의 지연 할당을 빼기 위해)
        for _ in 0..<3 { _ = try sh("echo 준비", timeout: 10) }

        let fd시작 = Self.열린fd수()
        let 스레드시작 = Self.스레드수()
        var 배경들: [pid_t] = []

        for _ in 0..<10 {
            _ = try sh("echo 보통", timeout: 10)
            let r = try sh("sleep 20 & echo $!", timeout: 8)
            if let p = pid_t(String(decoding: r.stdout, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)) { 배경들.append(p) }
        }
        defer { for p in 배경들 { kill(p, SIGKILL) } }

        let fd끝 = Self.열린fd수()
        let 스레드끝 = Self.스레드수()

        XCTAssertLessThanOrEqual(fd끝 - fd시작, 4, "fd가 \(fd시작) → \(fd끝)로 늘었다")
        XCTAssertLessThanOrEqual(스레드끝 - 스레드시작, 4, "스레드가 \(스레드시작) → \(스레드끝)로 늘었다")
    }

    static func 열린fd수() -> Int {
        var 수 = 0
        for fd in Int32(0)..<Int32(1024) where fcntl(fd, F_GETFD) != -1 { 수 += 1 }
        return 수
    }

    static func 스레드수() -> Int {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
        for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[i]) }
        vm_deallocate(mach_task_self_,
                      vm_address_t(UInt(bitPattern: threads)),
                      vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        return Int(count)
    }
}
