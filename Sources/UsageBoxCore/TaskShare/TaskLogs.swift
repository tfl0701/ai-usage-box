import Foundation

/// 클로드 기록 파일 하나에서 얻은 것. 대화 본문은 담지 않는다.
struct ClaudeLog {
    struct Use {
        var task: String
        var time: TimeInterval
        var amount: Double
    }

    struct Title {
        var custom: String?
        var automatic: String?
    }

    /// 하위 작업의 기록이면 부모 작업의 아이디. 파일 자리로 안다: `<프로젝트>/<부모>/…/<하위>.jsonl`
    let parent: String?
    /// 응답 아이디마다 하나. 응답 하나가 여러 줄에 나뉘어 같은 사용량으로 되풀이된다.
    private(set) var uses: [String: Use] = [:]
    private(set) var titles: [String: Title] = [:]
    /// 작업마다 처음 본 폴더.
    private(set) var folders: [String: String] = [:]

    init(parts: [String]) {
        parent = parts.count > 2 ? parts[1] : nil
    }

    mutating func read(_ line: JSONLine, since cutoff: TimeInterval) {
        var type, session, time, cwd, message, custom, automatic, request: JSONLine.Span?
        let whole = line.eachMember { key, value in
            if line.matches(key, "type") { type = value }
            else if line.matches(key, "message") { message = value }
            else if line.matches(key, "sessionId") { session = value }
            else if line.matches(key, "timestamp") { time = value }
            else if line.matches(key, "cwd") { cwd = value }
            else if line.matches(key, "requestId") { request = value }
            else if line.matches(key, "customTitle") { custom = value }
            else if line.matches(key, "aiTitle") { automatic = value }
        }
        guard whole, let type else { return }

        if let title = custom ?? automatic {
            guard let id = session.flatMap(line.string), let text = line.string(title) else { return }
            if custom != nil { titles[id, default: Title()].custom = TaskName.clean(text) }
            else { titles[id, default: Title()].automatic = TaskName.clean(text) }
            return
        }

        guard line.isString(type, "assistant"), let message else { return }
        var id, model, usage: JSONLine.Span?
        line.eachMember(in: message) { key, value in
            if line.matches(key, "id") { id = value }
            else if line.matches(key, "model") { model = value }
            else if line.matches(key, "usage") { usage = value }
        }
        guard let usage, let task = parent ?? session.flatMap(line.string) else { return }
        if folders[task] == nil, let folder = cwd.flatMap(line.string) { folders[task] = folder }
        guard let at = time.flatMap(line.string).flatMap(LogTime.seconds), at > cutoff,
              let key = (id ?? request).flatMap(line.string) else { return }

        var tokens = TokenCounts()
        line.eachMember(in: usage) { key, value in
            if line.matches(key, "input_tokens") { tokens.input = line.number(value) }
            else if line.matches(key, "cache_creation_input_tokens") { tokens.cacheWrite = line.number(value) }
            else if line.matches(key, "cache_read_input_tokens") { tokens.cacheRead = line.number(value) }
            else if line.matches(key, "output_tokens") { tokens.output = line.number(value) }
            else if line.matches(key, "cache_creation") {
                line.eachMember(in: value) { key, value in
                    if line.matches(key, "ephemeral_1h_input_tokens") { tokens.longCacheWrite = line.number(value) }
                }
            }
        }
        let prompt = tokens.input + tokens.cacheWrite + tokens.cacheRead
        let amount = TokenWeights.claude(model: model.flatMap(line.string) ?? "", prompt: prompt).amount(tokens)
        // 쓰는 도중의 줄에는 수가 덜 찼을 수 있어 큰 쪽을 남긴다.
        var use = uses[key] ?? Use(task: task, time: at, amount: amount)
        use.time = max(use.time, at)
        use.amount = max(use.amount, amount)
        uses[key] = use
    }

    mutating func forget(before cutoff: TimeInterval) {
        uses = uses.filter { $0.value.time > cutoff }
    }

    /// 여러 파일을 합쳐 작업별로 낸다. 이어 연 대화는 앞 대화의 응답을 새 파일에 옮겨 적으므로,
    /// 같은 응답은 **먼저 만든 파일**의 작업에 한 번만 센다. `logs`는 만든 차례로 준다.
    static func tasks(_ logs: [ClaudeLog]) -> [TaskAmount] {
        var seen: [String: Use] = [:]
        var titles: [String: Title] = [:]
        var folders: [String: String] = [:]
        for log in logs {
            for (id, use) in log.uses {
                if var old = seen[id] {
                    old.amount = max(old.amount, use.amount)
                    seen[id] = old
                } else {
                    seen[id] = use
                }
            }
            for (task, title) in log.titles {
                if let custom = title.custom { titles[task, default: Title()].custom = custom }
                if let automatic = title.automatic { titles[task, default: Title()].automatic = automatic }
            }
            // 하위 작업은 다른 폴더에서 돌기도 하므로 부모의 폴더를 먼저 쓴다.
            for (task, folder) in log.folders where log.parent == nil || folders[task] == nil {
                folders[task] = folder
            }
        }
        var tasks: [String: TaskAmount] = [:]
        for use in seen.values {
            var task = tasks[use.task] ?? TaskAmount(key: use.task, name: "", amount: 0, lastUsed: 0)
            task.amount += use.amount
            task.lastUsed = max(task.lastUsed, use.time)
            tasks[use.task] = task
        }
        return tasks.values.map { task in
            var task = task
            let title = titles[task.key]
            if let name = [title?.custom, title?.automatic].compactMap({ $0 }).first(where: { !$0.isEmpty }) {
                task.name = name
            } else if let name = TaskName.folder(folders[task.key]) {
                task.name = "폴더 · \(name)"
                task.folder = folders[task.key]
            } else {
                task.name = "제목 없는 작업"
            }
            return task
        }
    }
}

/// 코덱스 기록 파일 하나에서 얻은 것.
struct CodexLog {
    private var folder: String?
    /// 마지막으로 본 누적값.
    private var total: TokenCounts?
    private var uses: [(time: TimeInterval, amount: Double)] = []

    mutating func read(_ line: JSONLine, since cutoff: TimeInterval) {
        var type, time, payload: JSONLine.Span?
        let whole = line.eachMember { key, value in
            if line.matches(key, "type") { type = value }
            else if line.matches(key, "timestamp") { time = value }
            else if line.matches(key, "payload") { payload = value }
        }
        guard whole, let type, let payload else { return }

        if line.isString(type, "session_meta") {
            guard folder == nil else { return }
            line.eachMember(in: payload) { key, value in
                if line.matches(key, "cwd") { folder = line.string(value) }
            }
            return
        }
        guard line.isString(type, "event_msg") else { return }
        var isCount = false
        var info: JSONLine.Span?
        line.eachMember(in: payload) { key, value in
            if line.matches(key, "type") { isCount = line.isString(value, "token_count") }
            else if line.matches(key, "info") { info = value }
        }
        guard isCount, let info else { return }
        var now, last: TokenCounts?
        line.eachMember(in: info) { key, value in
            if line.matches(key, "total_token_usage") { now = Self.counts(line, value) }
            else if line.matches(key, "last_token_usage") { last = Self.counts(line, value) }
        }
        guard let now else { return }

        // 앞 대화를 이어받아 누적값이 0이 아닌 채 시작하거나 누적값이 다시 0부터 시작하면
        // 이번 한 번의 양만 센다.
        let continues = total.map {
            now.input >= $0.input && now.cacheWrite >= $0.cacheWrite
                && now.cacheRead >= $0.cacheRead && now.output >= $0.output
        }
        let grown = continues == true ? now.grown(since: total!) : (last ?? now)
        total = now
        guard let at = time.flatMap(line.string).flatMap(LogTime.seconds), at > cutoff else { return }
        let amount = TokenWeights.codex.amount(grown)
        if amount > 0 { uses.append((at, amount)) }
    }

    /// 입력에는 캐시에서 읽은 것과 캐시에 쓴 것이 들어 있어 뺀다. 출력에는 생각한 토큰이 이미 들어 있다.
    private static func counts(_ line: JSONLine, _ span: JSONLine.Span) -> TokenCounts? {
        var input = 0.0
        var t = TokenCounts()
        let isObject = line.eachMember(in: span) { key, value in
            if line.matches(key, "input_tokens") { input = line.number(value) }
            else if line.matches(key, "cached_input_tokens") { t.cacheRead = line.number(value) }
            else if line.matches(key, "cache_write_input_tokens") { t.cacheWrite = line.number(value) }
            else if line.matches(key, "output_tokens") { t.output = line.number(value) }
        }
        t.input = max(0, input - t.cacheRead - t.cacheWrite)
        return isObject ? t : nil
    }

    mutating func forget(before cutoff: TimeInterval) {
        uses.removeAll { $0.time <= cutoff }
    }

    /// 같은 폴더에서 한 일을 합친다.
    static func tasks(_ logs: [CodexLog]) -> [TaskAmount] {
        var tasks: [String: TaskAmount] = [:]
        for log in logs {
            let key = log.folder.map { ($0 as NSString).standardizingPath } ?? ""
            for use in log.uses {
                var task = tasks[key] ?? TaskAmount(
                    key: key, name: TaskName.folder(key) ?? "폴더 이름 없음", amount: 0, lastUsed: 0,
                    folder: log.folder
                )
                task.amount += use.amount
                task.lastUsed = max(task.lastUsed, use.time)
                tasks[key] = task
            }
        }
        return Array(tasks.values)
    }
}

enum TaskName {
    /// 화면 한 줄에 놓을 수 있게 다듬는다. 줄바꿈과 보이지 않는 제어 글자를 없앤다.
    static func clean(_ text: String) -> String {
        let visible = text.unicodeScalars.map { scalar -> Character in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return " "
            // 글의 방향을 뒤집는 글자는 옆의 숫자까지 뒤섞는다. 그림 글자를 잇는 것은 남긴다.
            case .format where scalar != "\u{200D}": return " "
            default: return Character(scalar)
            }
        }
        return String(String(visible).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }

    static func folder(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let name = clean((path as NSString).lastPathComponent)
        return name.isEmpty ? nil : name
    }
}
