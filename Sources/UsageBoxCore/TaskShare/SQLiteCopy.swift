import Darwin
import Foundation
import SQLite3

/// 다른 프로그램이 쓰고 있을 수 있는 SQLite 파일을 메모리에 옮겨 읽는다.
///
/// 원본은 SQLite로 열지 않는다. 읽기 전용으로 열어도 잠금을 걸거나 옆 파일을 만들고, `immutable`은
/// 바뀌는 파일에 쓰면 안 되기 때문이다. 바이트를 그대로 읽고, 읽는 동안 바뀌지 않았는지 본다.
///
/// WAL 방식이면 옆의 `-wal`에서 확정된 페이지를 겹친다. 본 파일에 반쯤 옮겨 적힌 상태라도 그 페이지는
/// 모두 `-wal`에 있으므로 온전한 사본이 된다. `-wal`은 본 파일보다 나중에 읽는다. 그사이 뒤에 덧붙은
/// 것은 괜찮고, 처음부터 다시 쓰이면 머리글이 달라진다.
final class SQLiteCopy {
    enum Failure: Error {
        /// 읽는 동안 바뀌었다. 다시 읽으면 된다.
        case changing
        /// 없거나, 읽을 수 없거나, SQLite 파일이 아니다.
        case unusable
    }

    /// 이보다 크면 읽지 않는다.
    static let limit = 256 << 20
    /// 조회에 쓸 수 있는 시간(초). 망가진 자료에서 끝나지 않는 조회를 끊는다.
    static let patience: TimeInterval = 1

    /// 버리는 즉시 시스템에 돌려주는 메모리. malloc은 큰 자리를 쥐고 있을 수 있다. 새 자리는 0으로 차 있다.
    ///
    /// 자리(`bytes`)만 꺼내 쓰는 동안에는 이 객체가 먼저 버려지지 않게 `withExtendedLifetime`으로 붙든다.
    private final class Block {
        let bytes: UnsafeMutableRawPointer
        let size: Int

        init?(_ size: Int) {
            guard size > 0, let new = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
                  new != MAP_FAILED else { return nil }
            bytes = new
            self.size = size
        }

        deinit { munmap(bytes, size) }
    }

    private var block: Block
    private var bytes: UnsafeMutableRawPointer { block.bytes }
    private var size: Int { block.size }
    private var db: OpaquePointer?
    private var deadline = 0.0

    /// - Parameter whileReading: 본 파일을 읽은 직후에 부른다(시험용).
    init(path: String, whileReading: () -> Void = {}) throws {
        guard let (stamp, fd) = FileStamp.open(path) else { throw Failure.unusable }
        defer { close(fd) }
        guard stamp.size >= 512, stamp.size <= off_t(Self.limit), let block = Block(Int(stamp.size)) else { throw Failure.unusable }
        self.block = block
        let wal = try Self.walHeader(path)
        guard Self.fill(bytes, size, from: fd) else { throw Failure.changing }
        whileReading()
        guard memcmp(bytes, "SQLite format 3", 16) == 0 else { throw Failure.unusable }
        let usesWAL = byte(18) == 2
        if usesWAL, let wal {
            let log = try Self.readAll(path + "-wal")
            do {
                try withExtendedLifetime(log) { try overlay(log, header: wal) }
            } catch Failure.unusable where FileStamp(path: path) != stamp {
                // 읽는 사이 바뀌어 짝이 안 맞은 것이다.
                throw Failure.changing
            }
        }
        guard FileStamp(path: path) == stamp, try Self.walHeader(path) == wal else { throw Failure.changing }
        // 되돌리기 자료가 있으면 거래가 끝나지 않은 것이다.
        if !usesWAL, let journal = FileStamp(path: path + "-journal"), journal.size > 0 { throw Failure.changing }
        // 사본에는 옆 파일이 없다. 머리글의 WAL 표시를 끈다.
        bytes.storeBytes(of: 1, toByteOffset: 18, as: UInt8.self)
        bytes.storeBytes(of: 1, toByteOffset: 19, as: UInt8.self)
        try withExtendedLifetime(self) { try openCopy() }
    }

    deinit { sqlite3_close_v2(db) }

    private func byte(_ at: Int) -> UInt8 { bytes.load(fromByteOffset: at, as: UInt8.self) }

    /// 머리글에 적힌 쪽 수(시험용).
    var headerPages: Int { Int(UInt32(bigEndian: bytes.load(fromByteOffset: 28, as: UInt32.self))) }

    private func openCopy() throws {
        guard sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              sqlite3_deserialize(db, "main", bytes.assumingMemoryBound(to: UInt8.self), Int64(size), Int64(size),
                                  UInt32(SQLITE_DESERIALIZE_READONLY)) == SQLITE_OK
        else { throw Failure.unusable }
        // 값 하나가 파일보다 클 수는 없다.
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, Int32(size))
        sqlite3_progress_handler(db, 1000, { context in
            let copy = Unmanaged<SQLiteCopy>.fromOpaque(context!).takeUnretainedValue()
            return ProcessInfo.processInfo.systemUptime > copy.deadline ? 1 : 0
        }, Unmanaged.passUnretained(self).toOpaque())
        deadline = ProcessInfo.processInfo.systemUptime + Self.patience
        let guards = "PRAGMA cell_size_check=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY; PRAGMA query_only=ON"
        guard sqlite3_exec(db, guards, nil, nil, nil) == SQLITE_OK else { throw Failure.unusable }
    }

    /// 열쇠마다 한 줄을 찾아 첫 칸(열쇠와 같아야 한다)과 둘째 칸을 읽는다. 모두 합쳐 `patience`까지만 돈다.
    /// - Returns: 찾은 줄의 둘째 칸. NULL이면 빈 글자다. 조회가 끝까지 돌지 못했으면 nil.
    func values(_ sql: String, keys: [String]) -> [String: String]? {
        // SQLite는 조회하는 내내 이 객체의 메모리와 이 객체(진행 확인)를 쓴다.
        withExtendedLifetime(self) { query(sql, keys: keys) }
    }

    private func query(_ sql: String, keys: [String]) -> [String: String]? {
        deadline = ProcessInfo.processInfo.systemUptime + Self.patience
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        var out: [String: String] = [:]
        for key in keys {
            sqlite3_reset(statement)
            guard sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
            else { return nil }
            switch sqlite3_step(statement) {
            case SQLITE_DONE: continue
            case SQLITE_ROW:
                guard let found = sqlite3_column_text(statement, 0), String(cString: found) == key else { return nil }
                out[key] = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            default: return nil
            }
        }
        return out
    }

    // MARK: - 파일 읽기

    private static func fill(_ buffer: UnsafeMutableRawPointer, _ size: Int, from fd: Int32) -> Bool {
        var done = 0
        while done < size {
            let n = pread(fd, buffer + done, size - done, off_t(done))
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            done += n
        }
        return true
    }

    /// `-wal`의 머리글 32바이트. 파일이 없거나 비었으면 nil.
    private static func walHeader(_ path: String) throws -> [UInt8]? {
        guard let (stamp, fd) = FileStamp.open(path + "-wal") else {
            if errno == ENOENT { return nil }
            throw Failure.unusable
        }
        defer { close(fd) }
        guard stamp.size > 0 else { return nil }
        var header = [UInt8](repeating: 0, count: 32)
        guard header.withUnsafeMutableBytes({ fill($0.baseAddress!, 32, from: fd) }) else { throw Failure.changing }
        return header
    }

    private static func readAll(_ path: String) throws -> Block {
        guard let (stamp, fd) = FileStamp.open(path) else { throw Failure.changing }
        defer { close(fd) }
        guard stamp.size >= 32 else { throw Failure.changing }
        guard stamp.size <= off_t(limit), let block = Block(Int(stamp.size)) else { throw Failure.unusable }
        guard withExtendedLifetime(block, { fill(block.bytes, block.size, from: fd) }) else { throw Failure.changing }
        return block
    }

    // MARK: - WAL 겹치기

    /// 확정된 마지막 거래까지의 페이지를 사본에 겹친다. 형식: https://www.sqlite.org/fileformat2.html#walformat
    private func overlay(_ log: Block, header: [UInt8]) throws {
        let wal = UnsafeRawPointer(log.bytes)
        guard header.elementsEqual(UnsafeRawBufferPointer(start: wal, count: 32)) else { throw Failure.changing }
        func word(_ at: Int) -> UInt32 { UInt32(bigEndian: wal.load(fromByteOffset: at, as: UInt32.self)) }
        let magic = word(0), page = Int(word(8))
        guard magic & ~1 == 0x377f_0682 else { return }
        let bigEndian = magic & 1 == 1
        var sum: (UInt32, UInt32) = (0, 0)
        func add(_ range: Range<Int>) {
            for at in stride(from: range.lowerBound, to: range.upperBound, by: 8) {
                let a = wal.load(fromByteOffset: at, as: UInt32.self)
                let b = wal.load(fromByteOffset: at + 4, as: UInt32.self)
                sum.0 = sum.0 &+ (bigEndian ? UInt32(bigEndian: a) : UInt32(littleEndian: a)) &+ sum.1
                sum.1 = sum.1 &+ (bigEndian ? UInt32(bigEndian: b) : UInt32(littleEndian: b)) &+ sum.0
            }
        }
        add(0..<24)
        guard sum == (word(24), word(28)) else { return }
        // 본 파일의 쪽 크기는 두 바이트이고, 65536은 1로 적는다.
        let mainPage = Int(byte(16)) << 8 | Int(byte(17))
        guard page == (mainPage == 1 ? 65536 : mainPage), page >= 512, page & (page - 1) == 0 else { throw Failure.unusable }

        // 소금과 검사합이 맞는 데까지가 이번에 쓴 것이고, 그 가운데 마지막 확정 표시까지만 쓴다.
        var frames: [(page: Int, data: Int)] = [], committed = 0, pages = 0
        var at = 32
        while at + 24 + page <= log.size, word(at + 8) == word(16), word(at + 12) == word(20) {
            add(at..<at + 8)
            add(at + 24..<at + 24 + page)
            guard sum == (word(at + 16), word(at + 20)) else { break }
            frames.append((Int(word(at)), at + 24))
            if word(at + 4) > 0 { committed = frames.count; pages = Int(word(at + 4)) }
            at += 24 + page
        }
        guard committed > 0 else { return }
        let whole = pages * page
        if whole != size {
            guard whole <= Self.limit, let new = Block(whole) else { throw Failure.unusable }
            withExtendedLifetime((new, block)) { _ = memcpy(new.bytes, bytes, min(size, whole)) }
            block = new
        }
        for frame in frames[..<committed] where (1...pages).contains(frame.page) {
            memcpy(bytes + (frame.page - 1) * page, wal + frame.data, page)
        }
        // 머리글의 쪽 수는 24~27(바뀐 횟수)과 92~95(쪽 수를 적은 때의 횟수)가 같을 때만 쓰인다. WAL 방식에서는
        // 둘 다 낡아 있을 수 있으니 확정된 쪽 수로 맞춘다. https://www.sqlite.org/fileformat2.html#in_header_database_size
        bytes.storeBytes(of: UInt32(pages).bigEndian, toByteOffset: 28, as: UInt32.self)
        memcpy(bytes + 92, bytes + 24, 4)
    }
}
