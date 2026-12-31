import Foundation

public protocol TaskShareScanning: AnyObject {
    /// 기록을 훑어 AI마다 작업별 비중을 낸다. 멈췄으면 nil.
    /// 결과에서 빠진 AI는 자료가 바뀌는 중이라 이번에 알 수 없는 것이다. 앞의 값을 두고 다음에 다시 묻는다.
    func scan(_ providers: Set<Provider>, now: Date, isCancelled: () -> Bool) -> [Provider: TaskShareState]?
}

/// 이 맥에 남은 각 도구의 기록에서 최근 24시간의 작업별 비중을 낸다.
///
/// 기록은 읽기만 하고, 얻은 것은 이 객체의 메모리에만 있다. 버리면 함께 사라진다.
/// 한 AI의 기록을 읽지 못해도 다른 AI에는 영향이 없다.
/// 한 번에 한 곳에서만 부른다(TaskShareCenter가 줄을 세운다).
public final class TaskShareScanner: TaskShareScanning {
    /// 작업별로 나눌 자료가 있는 AI.
    public static let supported: Set<Provider> = [.claude, .codex, .gemini, .antigravity, .grok]
    static let window: TimeInterval = 24 * 60 * 60

    private struct Tracked<Log> {
        var position = LogPosition()
        var created: TimeInterval
        var log: Log
    }

    /// 안티그래비티의 명령줄 도구와 앱. 형식이 같고 한도를 함께 쓴다.
    private static let agyRoots = [".gemini/antigravity-cli", ".gemini/antigravity"]

    private struct AgyRoot {
        var logs: [String: Tracked<AgyLog>] = [:]
        var folders = AgyFolders()
    }

    private struct GrokSession {
        var usage: FileStamp?
        var meta: FileStamp?
        var created: TimeInterval
        var log = GrokLog()
    }

    private struct GrokBotFile {
        var stamp: FileStamp
        var record: GrokBotRecord
    }

    private enum GrokReading {
        case done
        case unreadable
        case cancelled
    }

    private enum GrokTitles: String, CaseIterable {
        case meta = "meta.json"
        case summary = "summary.json"

        func list(home: String) -> LogFolder.Listing {
            switch self {
            case .meta: return LogFolder.list(home: home, sub: ".grok/agent-host/sessions", each: "usage.json")
            case .summary:
                let found = LogFolder.list(home: home, sub: ".grok/sessions", suffix: "/usage.json")
                guard case .files(let files) = found else { return found }
                return .files(files.filter { $0.parts.count == 3 })
            }
        }

        func read(_ data: Data, into log: inout GrokLog) -> Bool {
            switch self {
            case .meta: return log.readMeta(data)
            case .summary: return log.readSummary(data)
            }
        }
    }

    /// 한 기록 폴더를 훑은 결과.
    private enum Found<Log> {
        case logs([Log])
        case missing
        case unreadable
        case cancelled
    }

    private let home: String
    private var claude: [String: Tracked<ClaudeLog>] = [:]
    private var codex: [String: Tracked<CodexLog>] = [:]
    private var agy: [String: AgyRoot] = [:]
    private var grok: [String: GrokSession] = [:]
    private var grokBots: [String: GrokBotFile] = [:]
    /// 마지막 훑기에서 읽은 기록의 바이트(시험과 측정용).
    private(set) var lastBytesRead = 0

    /// 폴더를 알아 둔 안티그래비티 대화(시험용).
    var knownConversations: Set<String> { Set(agy.values.flatMap(\.folders.known.keys)) }

    public init(home: String = NSHomeDirectory()) { self.home = home }

    public func scan(
        _ providers: Set<Provider>, now: Date, isCancelled: () -> Bool
    ) -> [Provider: TaskShareState]? {
        // 읽지 않게 된 AI의 자료는 멈추든 말든 먼저 버린다.
        let agyProviders = providers.intersection([.gemini, .antigravity])
        if !providers.contains(.claude) { claude = [:] }
        if !providers.contains(.codex) { codex = [:] }
        if agyProviders.isEmpty { agy = [:] }
        if !providers.contains(.grok) { grok = [:]; grokBots = [:] }
        let cutoff = now.timeIntervalSince1970 - Self.window
        let reader = LogReader()
        lastBytesRead = 0
        defer { lastBytesRead += reader.bytesRead }
        var out: [Provider: TaskShareState] = [:]

        if providers.contains(.claude), !isCancelled() {
            out[.claude] = state(update(
                &claude, from: LogFolder.list(home: home, sub: ".claude/projects"), cutoff: cutoff,
                reader: reader, isCancelled: isCancelled, pick: Self.withParents,
                make: { ClaudeLog(parts: $0.parts) }, read: { $0.read($1, since: cutoff) }, forget: { $0.forget(before: cutoff) }
            ), tasks: ClaudeLog.tasks)
        }
        if providers.contains(.codex), !isCancelled() {
            out[.codex] = state(update(
                &codex, from: LogFolder.list(home: home, sub: ".codex/sessions"), cutoff: cutoff,
                reader: reader, isCancelled: isCancelled,
                make: { _ in CodexLog() }, read: { $0.read($1, since: cutoff) }, forget: { $0.forget(before: cutoff) }
            ), tasks: CodexLog.tasks)
        }
        if !agyProviders.isEmpty, !isCancelled() {
            out.merge(scanAgy(agyProviders, cutoff: cutoff, reader: reader, isCancelled: isCancelled)) { $1 }
        }
        if providers.contains(.grok), !isCancelled() {
            out[.grok] = scanGrok(cutoff: cutoff, isCancelled: isCancelled)
        }
        return isCancelled() ? nil : out
    }

    /// 하위 작업만 최근에 돈 부모의 파일도 읽는다. 제목이 거기 있다.
    private static func withParents(_ recent: [LogFile], _ all: [LogFile]) -> [LogFile] {
        let parents = Set(recent.filter { $0.parts.count > 2 }.map { "\($0.parts[0])/\($0.parts[1]).jsonl" })
        let have = Set(recent.map(\.path))
        return recent + all.filter { parents.contains($0.parts.joined(separator: "/")) && !have.contains($0.path) }
    }

    private func state<Log>(_ found: Found<Log>, tasks: ([Log]) -> [TaskAmount]) -> TaskShareState {
        switch found {
        case .logs(let logs): return TaskShareRanking.state(for: tasks(logs))
        case .missing: return .empty
        case .unreadable: return .unavailable
        case .cancelled: return .calculating
        }
    }

    /// 최근에 바뀐 파일의 늘어난 줄을 읽어 `tracked`에 쌓고, 파일을 만든 차례로 준다.
    private func update<Log>(
        _ tracked: inout [String: Tracked<Log>], from listing: LogFolder.Listing, cutoff: TimeInterval,
        reader: LogReader, isCancelled: () -> Bool,
        pick: (_ recent: [LogFile], _ all: [LogFile]) -> [LogFile] = { recent, _ in recent }, make: (LogFile) -> Log,
        read: (inout Log, JSONLine) -> Void, forget: (inout Log) -> Void
    ) -> Found<Log> {
        let all: [LogFile]
        switch listing {
        case .missing: tracked = [:]; return .missing
        case .unreadable: tracked = [:]; return .unreadable
        case .files(let found): all = found
        }
        // 24시간 동안 바뀌지 않은 파일에는 최근 기록이 없다.
        let files = pick(all.filter { $0.modified > cutoff }, all)
        let paths = Set(files.map(\.path))
        tracked = tracked.filter { paths.contains($0.key) }

        for file in files {
            if isCancelled() { return .cancelled }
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
        return .logs(tracked.sorted { ($0.value.created, $0.key) < ($1.value.created, $1.key) }.map(\.value.log))
    }

    // MARK: - 제미나이와 안티그래비티

    /// 둘은 같은 기록을 쓴다. 한도가 갈리는 대로, 제미나이 모델이 쓴 것과 그 밖의 모델이 쓴 것으로 나눈다.
    private func scanAgy(
        _ providers: Set<Provider>, cutoff: TimeInterval, reader: LogReader, isCancelled: () -> Bool
    ) -> [Provider: TaskShareState] {
        var logs: [(log: AgyLog, folder: String?)] = []
        /// 읽지 못한 것이 있는 AI. 일부만으로 낸 비중은 틀린 값이라 보이지 않는다.
        var broken: Set<Provider> = []
        /// 바뀌는 중이라 이번에는 알 수 없는 AI.
        var pending: Set<Provider> = []
        for sub in Self.agyRoots {
            var root = agy.removeValue(forKey: sub) ?? AgyRoot()
            defer { agy[sub] = root }
            let found = update(
                &root.logs,
                from: LogFolder.list(home: home, sub: sub + "/brain", each: ".system_generated/logs/transcript_full.jsonl"),
                cutoff: cutoff, reader: reader, isCancelled: isCancelled,
                make: { AgyLog(parts: $0.parts) }, read: { $0.read($1, since: cutoff) }, forget: { $0.forget(before: cutoff) }
            )
            switch found {
            case .missing: root.folders = AgyFolders()
            case .unreadable: root.folders = AgyFolders(); broken = providers
            case .cancelled: return [:]
            case .logs(let read):
                // 켜 둔 AI가 쓴 대화만 본다.
                let used = read.filter { !$0.providers.isDisjoint(with: providers) }
                guard let path = LogFolder.path(home: home, sub: sub + "/conversation_summaries.db") else { continue }
                let answer = root.folders.update(Set(used.map(\.conversation)), database: path, isCancelled: isCancelled)
                let known = root.folders.known
                if answer != .found {
                    let affected = used.filter { known[$0.conversation] == nil }.flatMap(\.providers)
                    if answer == .changing { pending.formUnion(affected) } else { broken.formUnion(affected) }
                }
                logs += used.map { ($0, known[$0.conversation]) }
            }
        }
        var out: [Provider: TaskShareState] = [:]
        for provider in providers where broken.contains(provider) || !pending.contains(provider) {
            out[provider] = broken.contains(provider)
                ? .unavailable : TaskShareRanking.state(for: AgyLog.tasks(logs, of: provider))
        }
        return out
    }

    // MARK: - 그록

    private func scanGrok(cutoff: TimeInterval, isCancelled: () -> Bool) -> TaskShareState {
        let readings = [
            readGrokSessions(cutoff: cutoff, isCancelled: isCancelled),
            readGrokBots(cutoff: cutoff, isCancelled: isCancelled),
        ]
        if readings.contains(.cancelled) { return .calculating }
        // 일부만으로 낸 비중은 틀린 값이라 보이지 않는다.
        if readings.contains(.unreadable) { return .unavailable }
        let bots = GrokBotRecord.tasks(grokBots.values.map(\.record), since: cutoff)
        let unit: TaskShareUnit = bots.isEmpty ? .tokens : .requests
        let ordered = grok.sorted { ($0.value.created, $0.key) < ($1.value.created, $1.key) }
        return TaskShareRanking.state(for: bots + GrokLog.tasks(ordered.map { ($0.key, $0.value.log) }, by: unit), unit: unit)
    }

    private func readGrokSessions(cutoff: TimeInterval, isCancelled: () -> Bool) -> GrokReading {
        var files: [(file: LogFile, titles: GrokTitles)] = []
        for titles in GrokTitles.allCases {
            switch titles.list(home: home) {
            case .missing: continue
            case .unreadable: grok = [:]; return .unreadable
            case .files(let found): files += found.filter { $0.modified > cutoff }.map { ($0, titles) }
            }
        }
        let paths = Set(files.map(\.file.path))
        grok = grok.filter { paths.contains($0.key) }

        var failed = false
        for (file, titles) in files {
            if isCancelled() { return .cancelled }
            var session = grok[file.path] ?? GrokSession(created: file.created)
            session.created = file.created
            session.log.turns.removeAll { $0.time <= cutoff }
            // 통째로 다시 써지는 파일이라 바뀌었으면 처음부터 읽는다. 읽지 못했으면 앞의 값을 두고 다음에 다시 읽는다.
            let usage = FileStamp(path: file.path)
            if usage == nil || usage != session.usage {
                if let data = readSmall(file.path), session.log.readUsage(data, since: cutoff) { session.usage = usage }
                else if session.usage == nil { failed = true }
            }
            let metaPath = String(file.path.dropLast("usage.json".count)) + titles.rawValue
            let meta = FileStamp(path: metaPath)
            if !session.log.turns.isEmpty, let meta, meta != session.meta, let data = readSmall(metaPath),
               titles.read(data, into: &session.log) {
                session.meta = meta
            }
            grok[file.path] = session
        }
        return failed ? .unreadable : .done
    }

    private func readGrokBots(cutoff: TimeInterval, isCancelled: () -> Bool) -> GrokReading {
        let files: [LogFile]
        switch LogFolder.list(home: home, sub: GrokBotRecord.folder, suffix: ".kblob") {
        case .missing: grokBots = [:]; return .done
        case .unreadable: grokBots = [:]; return .unreadable
        case .files(let found): files = found
        }
        let paths = Set(files.map(\.path))
        grokBots = grokBots.filter { paths.contains($0.key) }

        var failed = false
        for file in files {
            if isCancelled() { return .cancelled }
            guard let stamp = FileStamp(path: file.path), stamp != grokBots[file.path]?.stamp else { continue }
            guard let head = FileStamp.readHead(file.path, count: GrokBotRecord.headLength) else {
                failed = failed || grokBots[file.path] == nil
                continue
            }
            lastBytesRead += head.count
            switch GrokBotRecord.kind(head: head) {
            case .other:
                grokBots[file.path] = GrokBotFile(stamp: stamp, record: .other)
            case .talk(let bot) where stamp.modified <= cutoff:
                grokBots[file.path] = GrokBotFile(stamp: stamp, record: .talk(bot: bot, requests: [:]))
            case .names, .talk:
                if let data = readSmall(file.path), let record = GrokBotRecord(data) {
                    grokBots[file.path] = GrokBotFile(stamp: stamp, record: record)
                } else if grokBots[file.path] == nil {
                    failed = true
                }
            }
        }
        return failed ? .unreadable : .done
    }

    private func readSmall(_ path: String) -> Data? {
        let data = FileStamp.read(path)
        lastBytesRead += data?.count ?? 0
        return data
    }
}
