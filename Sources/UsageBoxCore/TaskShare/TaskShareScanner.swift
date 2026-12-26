import Foundation

public protocol TaskShareScanning: AnyObject {
    /// 기록을 훑어 AI마다 작업별 비중을 낸다. 멈췄으면 nil.
    func scan(_ providers: Set<Provider>, now: Date, isCancelled: () -> Bool) -> [Provider: TaskShareState]?
}

/// 이 맥에 남은 클로드와 코덱스의 기록에서 최근 24시간의 작업별 비중을 낸다.
///
/// 기록은 읽기만 하고, 얻은 것은 이 객체의 메모리에만 있다. 버리면 함께 사라진다.
/// 한 번에 한 곳에서만 부른다(TaskShareCenter가 줄을 세운다).
public final class TaskShareScanner: TaskShareScanning {
    /// 작업별로 나눌 자료가 있는 AI.
    public static let supported: Set<Provider> = [.claude, .codex]
    static let window: TimeInterval = 24 * 60 * 60

    private struct Tracked<Log> {
        var position = LogPosition()
        var created: TimeInterval
        var log: Log
    }

    private let home: String
    private var claude: [String: Tracked<ClaudeLog>] = [:]
    private var codex: [String: Tracked<CodexLog>] = [:]
    /// 마지막 훑기에서 읽은 바이트(시험과 측정용).
    private(set) var lastBytesRead = 0

    public init(home: String = NSHomeDirectory()) { self.home = home }

    public func scan(
        _ providers: Set<Provider>, now: Date, isCancelled: () -> Bool
    ) -> [Provider: TaskShareState]? {
        // 읽지 않게 된 AI의 자료는 멈추든 말든 먼저 버린다.
        if !providers.contains(.claude) { claude = [:] }
        if !providers.contains(.codex) { codex = [:] }
        let cutoff = now.timeIntervalSince1970 - Self.window
        let reader = LogReader()
        defer { lastBytesRead = reader.bytesRead }
        var out: [Provider: TaskShareState] = [:]

        if providers.contains(.claude), !isCancelled() {
            out[.claude] = scan(
                folder: ".claude/projects", tracked: &claude, cutoff: cutoff, reader: reader, isCancelled: isCancelled,
                pick: Self.withParents, make: { ClaudeLog(parts: $0.parts) },
                read: { $0.read($1, since: cutoff) }, forget: { $0.forget(before: cutoff) }, tasks: ClaudeLog.tasks
            )
        }
        if providers.contains(.codex), !isCancelled() {
            out[.codex] = scan(
                folder: ".codex/sessions", tracked: &codex, cutoff: cutoff, reader: reader, isCancelled: isCancelled,
                pick: { recent, _ in recent }, make: { _ in CodexLog() },
                read: { $0.read($1, since: cutoff) }, forget: { $0.forget(before: cutoff) }, tasks: CodexLog.tasks
            )
        }
        return isCancelled() ? nil : out
    }

    /// 하위 작업만 최근에 돈 부모의 파일도 읽는다. 제목이 거기 있다.
    private static func withParents(_ recent: [LogFile], _ all: [LogFile]) -> [LogFile] {
        let parents = Set(recent.filter { $0.parts.count > 2 }.map { "\($0.parts[0])/\($0.parts[1]).jsonl" })
        let have = Set(recent.map(\.path))
        return recent + all.filter { parents.contains($0.parts.joined(separator: "/")) && !have.contains($0.path) }
    }

    private func scan<Log>(
        folder: String, tracked: inout [String: Tracked<Log>], cutoff: TimeInterval,
        reader: LogReader, isCancelled: () -> Bool,
        pick: (_ recent: [LogFile], _ all: [LogFile]) -> [LogFile], make: (LogFile) -> Log,
        read: (inout Log, JSONLine) -> Void, forget: (inout Log) -> Void, tasks: ([Log]) -> [TaskAmount]
    ) -> TaskShareState {
        let all: [LogFile]
        switch LogFolder.list(home: home, sub: folder) {
        case .missing: tracked = [:]; return .empty
        case .unreadable: tracked = [:]; return .unavailable
        case .files(let found): all = found
        }
        // 24시간 동안 바뀌지 않은 파일에는 최근 기록이 없다.
        let files = pick(all.filter { $0.modified > cutoff }, all)
        let paths = Set(files.map(\.path))
        tracked = tracked.filter { paths.contains($0.key) }

        for file in files {
            if isCancelled() { return .calculating }
            var item = tracked.removeValue(forKey: file.path) ?? Tracked(created: file.created, log: make(file))
            forget(&item.log)
            // 줄을 읽으며 생긴 임시 객체가 파일이 끝날 때까지 쌓이지 않게 한다.
            autoreleasepool {
                var log = item.log
                reader.read(file.path, from: &item.position, isCancelled: isCancelled,
                            restart: { log = make(file) }, line: { read(&log, JSONLine($0)) })
                item.log = log
            }
            item.created = file.created
            tracked[file.path] = item
        }
        let ordered = tracked.sorted { ($0.value.created, $0.key) < ($1.value.created, $1.key) }
        return TaskShareRanking.state(for: tasks(ordered.map(\.value.log)))
    }
}
