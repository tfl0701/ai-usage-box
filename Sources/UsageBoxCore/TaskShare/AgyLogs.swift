import Darwin
import Foundation

/// 안티그래비티 대화 기록 하나에서 얻은 것. 명령줄 도구와 앱이 같은 형식을 쓴다.
struct AgyLog {
    struct Use {
        var time: TimeInterval
        var amount: Double
        var provider: Provider
    }

    let conversation: String
    /// 기록의 차례 번호마다 하나.
    private(set) var uses: [Int: Use] = [:]
    /// 모델이 적히지 않은 줄은 바로 앞의 모델로 본다. 모델은 토큰이 적힌 줄에만 적힌다.
    private var model = "gemini"

    /// 이 대화에서 쓴 AI. 한 대화에서 모델을 바꿔 쓰면 둘이다.
    var providers: Set<Provider> { Set(uses.values.map(\.provider)) }

    init(parts: [String]) { conversation = parts.first ?? "" }

    mutating func read(_ line: JSONLine, since cutoff: TimeInterval) {
        var tokens = TokenCounts()
        var step, time, model: JSONLine.Span?
        var hasTokens = false
        let whole = line.eachMember { key, value in
            // 캐시에서 읽은 양은 입력에 들어 있지 않다. 출력에는 생각한 토큰이 들어 있다.
            if line.matches(key, "input_tokens") { tokens.input = line.number(value); hasTokens = true }
            else if line.matches(key, "output_tokens") { tokens.output = line.number(value); hasTokens = true }
            else if line.matches(key, "cache_read_tokens") { tokens.cacheRead = line.number(value) }
            else if line.matches(key, "step_index") { step = value }
            else if line.matches(key, "created_at") { time = value }
            else if line.matches(key, "model") { model = value }
        }
        guard whole, hasTokens else { return }
        if let name = model.flatMap(line.string), !name.isEmpty { self.model = name.lowercased() }
        guard let step, let at = time.flatMap(line.string).flatMap(LogTime.seconds), at > cutoff else { return }
        let isGemini = self.model.hasPrefix("gemini")
        let weights = isGemini ? TokenWeights.gemini(model: self.model)
            : TokenWeights.claude(model: self.model, prompt: tokens.input + tokens.cacheRead)
        uses[Int(line.number(step))] = Use(time: at, amount: weights.amount(tokens), provider: isGemini ? .gemini : .antigravity)
    }

    mutating func forget(before cutoff: TimeInterval) {
        uses = uses.filter { $0.value.time > cutoff }
    }

    /// 같은 폴더에서 한 대화를 합친다.
    static func tasks(_ logs: [(log: AgyLog, folder: String?)], of provider: Provider) -> [TaskAmount] {
        var tasks: [String: TaskAmount] = [:]
        for (log, folder) in logs {
            let key = folder.map { ($0 as NSString).standardizingPath } ?? ""
            for use in log.uses.values where use.provider == provider {
                var task = tasks[key] ?? TaskAmount(
                    key: key, name: TaskName.folder(key) ?? "폴더 이름 없음", amount: 0, lastUsed: 0, folder: folder
                )
                task.amount += use.amount
                task.lastUsed = max(task.lastUsed, use.time)
                tasks[key] = task
            }
        }
        return Array(tasks.values)
    }
}

/// 대화가 열린 폴더를 안티그래비티의 대화 목록에서 찾는다.
///
/// 목록은 SQLite 파일이고 대화 미리보기와 검색 자료도 들어 있다. 파일을 잠깐 메모리에 옮겨
/// 필요한 대화의 아이디와 폴더 두 칸만 고르고, 사본은 바로 버린다.
struct AgyFolders {
    enum Answer: Equatable {
        /// 물은 대화를 모두 찾아봤다. 목록에 없거나 폴더 없이 연 대화는 빠져 있다.
        case found
        /// 바뀌는 중이라 이번에는 알 수 없다.
        case changing
        /// 목록이 없거나 모양이 다르다.
        case unusable
    }

    private struct Asked: Equatable {
        var list: FileStamp?
        var wal: FileStamp?
        /// 찾지 못한 대화. 찾은 것은 `known`에서 빠졌다 돌아올 수 있으니 여기 두지 않는다.
        var missing: Set<String>
        var answer: Answer
    }

    /// 대화 아이디마다의 폴더. 한 번 찾은 것은 다시 묻지 않는다.
    private(set) var known: [String: String] = [:]
    /// 마지막으로 물은 것. 목록이 그대로면 찾지 못한 것을 다시 묻지 않는다.
    private var asked: Asked?

    /// `conversations`의 폴더를 찾아 `known`에 둔다. 그 밖의 대화는 잊는다.
    mutating func update(_ conversations: Set<String>, database: String, isCancelled: () -> Bool) -> Answer {
        known = known.filter { conversations.contains($0.key) }
        let unknown = conversations.subtracting(known.keys)
        guard !unknown.isEmpty else { return .found }
        for attempt in 0..<4 {
            if attempt > 0 { usleep(50_000) }
            if isCancelled() { return .changing }
            let list = FileStamp(path: database), wal = FileStamp(path: database + "-wal")
            if let asked, asked.list == list, asked.wal == wal, unknown.isSubset(of: asked.missing) {
                return asked.answer
            }
            do {
                let found = Self.read(unknown.sorted(), from: try SQLiteCopy(path: database))
                known.merge(found ?? [:]) { $1 }
                asked = Asked(list: list, wal: wal, missing: unknown.subtracting(known.keys), answer: found == nil ? .unusable : .found)
            } catch SQLiteCopy.Failure.changing {
                continue
            } catch {
                asked = Asked(list: list, wal: wal, missing: unknown, answer: .unusable)
            }
            return asked?.answer ?? .unusable
        }
        return .changing
    }

    private static func read(_ conversations: [String], from copy: SQLiteCopy) -> [String: String]? {
        let sql = "SELECT conversation_id, workspace_uris FROM conversation_summaries WHERE conversation_id = ?"
        guard let rows = copy.values(sql, keys: conversations) else { return nil }
        var out: [String: String] = [:]
        // 폴더 없이 연 대화는 비어 있다.
        for (id, uris) in rows where !uris.isEmpty {
            guard let list = try? JSONDecoder().decode([String].self, from: Data(uris.utf8)) else { return nil }
            // 첫째가 대화를 연 폴더이고, 나머지는 함께 보게 한 폴더다.
            if let path = list.first.flatMap(path) { out[id] = path }
        }
        return out
    }

    /// `file://` 주소의 경로. 한글이 그대로 적힌 것과 `%`로 바뀐 것이 섞여 있어도 푼다.
    private static func path(_ uri: String) -> String? {
        guard uri.hasPrefix("file:///") else { return nil }
        let path = String(uri.dropFirst("file://".count))
        return path.removingPercentEncoding ?? path
    }
}
