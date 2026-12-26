import Darwin
import Foundation

/// 기록 폴더에서 찾은 파일 하나.
struct LogFile: Equatable {
    var path: String
    /// 기록 폴더 아래의 경로 조각.
    var parts: [String]
    var modified: TimeInterval
    var created: TimeInterval
}

enum LogFolder {
    enum Listing: Equatable {
        case files([LogFile])
        case missing
        /// 권한이 없거나 심볼릭 링크를 지나야 한다.
        case unreadable
    }

    /// `home/sub` 아래의 `.jsonl`을 모두 찾는다. 심볼릭 링크는 어느 자리에 있어도 따라가지 않는다.
    static func list(home: String, sub: String) -> Listing {
        guard let real = realpath(home, nil) else { return .missing }
        defer { free(real) }
        let root = String(cString: real) + "/" + sub
        let fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return errno == ENOENT ? .missing : .unreadable }
        close(fd)

        guard let name = strdup(root) else { return .unreadable }
        defer { free(name) }
        var argv: [UnsafeMutablePointer<CChar>?] = [name, nil]
        guard let tree = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return .unreadable }
        defer { fts_close(tree) }
        var files: [LogFile] = []
        while let entry = fts_read(tree) {
            guard Int32(entry.pointee.fts_info) == FTS_F, let stat = entry.pointee.fts_statp else { continue }
            let path = String(cString: entry.pointee.fts_path)
            guard path.hasSuffix(".jsonl") else { continue }
            files.append(LogFile(
                path: path,
                parts: path.dropFirst(root.count).split(separator: "/").map(String.init),
                modified: seconds(stat.pointee.st_mtimespec),
                created: seconds(stat.pointee.st_birthtimespec)
            ))
        }
        return .files(files)
    }

    static func seconds(_ t: timespec) -> TimeInterval { Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
}

/// 파일을 어디까지 읽었나. 내용은 담지 않고, 앞부분이 그대로인지 볼 지문만 둔다.
struct LogPosition: Equatable {
    fileprivate var device: dev_t = 0
    fileprivate var inode: ino_t = 0
    fileprivate var size: off_t = 0
    fileprivate var modified: TimeInterval = 0
    /// 다음에 읽을 자리. 늘 줄의 처음이다(너무 긴 줄을 버리는 중일 때만 빼고).
    fileprivate var offset: off_t = 0
    fileprivate var discarding = false
    fileprivate var fingerprint: UInt64 = 0
}

/// 파일에서 새로 늘어난 줄만 읽는다. 읽는 자리 하나를 돌려쓰므로 파일 크기만큼 메모리를 쓰지 않는다.
final class LogReader {
    static let chunk = 1 << 20
    /// 이보다 긴 줄은 버린다. 사용량이 적힌 줄은 이보다 훨씬 짧다.
    static let maxLine = 8 << 20

    private var buffer: UnsafeMutablePointer<UInt8>
    private var capacity: Int
    private let chunk: Int
    private let maxLine: Int
    /// 읽은 바이트의 합(시험과 측정용).
    private(set) var bytesRead = 0

    init(chunk: Int = LogReader.chunk, maxLine: Int = LogReader.maxLine) {
        self.chunk = chunk
        self.maxLine = max(chunk, maxLine)
        capacity = chunk
        buffer = .allocate(capacity: chunk)
    }

    deinit { buffer.deallocate() }

    /// 지난번 자리부터 끝까지의 온전한 줄을 차례로 준다. 줄바꿈이 아직 없는 마지막 줄은 다음에 읽는다.
    ///
    /// 파일이 줄었거나 다른 파일로 바뀌었으면 `restart`를 부르고 처음부터 읽는다.
    /// 읽을 수 없으면 아무것도 바꾸지 않는다.
    func read(
        _ path: String, from position: inout LogPosition, isCancelled: () -> Bool,
        restart: () -> Void, line: (UnsafeBufferPointer<UInt8>) -> Void
    ) {
        // 파일이 그 사이 파이프나 링크로 바뀌었어도 멈추거나 따라가지 않게 연다.
        let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return }
        let modified = LogFolder.seconds(st.st_mtimespec)
        let sameFile = st.st_dev == position.device && st.st_ino == position.inode
        if sameFile, st.st_size == position.size, modified == position.modified { return }

        if !sameFile || st.st_size < position.offset || fingerprint(fd, before: position.offset) != position.fingerprint {
            position = LogPosition()
            position.device = st.st_dev
            position.inode = st.st_ino
            position.fingerprint = fingerprint(fd, before: 0)
            restart()
        }

        var held = 0   // buffer 앞쪽에 남은, 아직 끝나지 않은 줄의 길이
        var finished = false
        while !isCancelled() {
            if held == capacity { grow() }
            let n = pread(fd, buffer + held, capacity - held, position.offset + off_t(held))
            guard n > 0 else { finished = n == 0; break }
            bytesRead += n
            let end = held + n
            var start = 0
            var search = held
            while let hit = memchr(buffer + search, 0x0A, end - search) {
                let newline = UnsafeRawPointer(hit) - UnsafeRawPointer(buffer)
                if position.discarding { position.discarding = false }
                else { line(UnsafeBufferPointer(start: buffer + start, count: newline - start)) }
                start = newline + 1
                search = start
                if search == end { break }
            }
            held = end - start
            position.offset += off_t(start)
            if held >= maxLine { position.discarding = true }
            if position.discarding {
                position.offset += off_t(held)
                held = 0
            }
            if held > 0, start > 0 { memmove(buffer, buffer + start, held) }
        }
        position.fingerprint = fingerprint(fd, before: position.offset)
        // 끝까지 읽었을 때만 «이 크기까지 봤다»고 적는다. 멈췄으면 다음에 이어 읽는다.
        if finished {
            position.size = st.st_size
            position.modified = modified
        }
    }

    private func grow() {
        let next = min(maxLine, capacity * 2)
        let bigger = UnsafeMutablePointer<UInt8>.allocate(capacity: next)
        bigger.update(from: buffer, count: capacity)
        buffer.deallocate()
        buffer = bigger
        capacity = next
    }

    /// 읽은 끝자락 256바이트의 지문. 같은 크기로 고쳐 쓴 파일을 알아본다.
    private func fingerprint(_ fd: Int32, before offset: off_t) -> UInt64 {
        var tail = [UInt8](repeating: 0, count: 256)
        let want = min(off_t(tail.count), offset)
        let n = want > 0 ? pread(fd, &tail, Int(want), offset - want) : 0
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in tail.prefix(max(0, n)) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return hash
    }
}
