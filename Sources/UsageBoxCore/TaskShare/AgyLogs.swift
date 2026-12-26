import Darwin
import Foundation
import SQLite3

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
    /// 모델이 적히지 않은 줄은 바로 앞의 모델로 본다.
    private var model = "gemini"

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
        if let name = model.flatMap(line.string), !name.isEmpty { self.model = name }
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
/// 목록은 SQLite 파일이고 대화 미리보기와 검색 자료도 들어 있다. 여기서는 대화 아이디와 폴더
/// 두 칸만, 필요한 대화만 고른다. 도구가 쓰는 중일 수 있으므로 `immutable`로 연다. 그러면 잠금도
/// 걸지 않고 옆에 `-wal`, `-shm` 파일도 만들지 않는다. 대신 읽는 사이 바뀌었는지는 직접 본다.
enum AgyFolders {
    /// 대화 아이디마다의 폴더. 아직 목록에 없는 대화는 빠진다. 읽을 수 없거나 모양이 다르면 nil.
    static func find(_ conversations: [String], database: String) -> [String: String]? {
        for _ in 0..<3 {
            guard let before = FileStamp(path: database) else { return nil }
            let found = query(conversations, database: database)
            if FileStamp(path: database) == before { return found }
        }
        return nil
    }

    private static func query(_ conversations: [String], database: String) -> [String: String]? {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_NOMUTEX
        let uri = URL(fileURLWithPath: database).absoluteString + "?immutable=1"
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK else { return nil }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT conversation_id, workspace_uris FROM conversation_summaries WHERE conversation_id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }

        var out: [String: String] = [:]
        for id in conversations {
            sqlite3_reset(statement)
            sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            switch sqlite3_step(statement) {
            case SQLITE_DONE: continue
            case SQLITE_ROW: break
            default: return nil
            }
            guard let gotID = sqlite3_column_text(statement, 0), String(cString: gotID) == id,
                  let uris = sqlite3_column_text(statement, 1).map({ String(cString: $0) })
            else { return nil }
            // 폴더 없이 연 대화는 비어 있다.
            if uris.isEmpty { continue }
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
