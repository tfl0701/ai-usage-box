import Foundation

/// 그록 대화 하나에서 얻은 것. 통째로 다시 써지는 작은 파일 둘(사용량과 제목)에서 온다.
struct GrokLog {
    struct Turn {
        var id: String
        var time: TimeInterval
        var amount: Double
    }

    var turns: [Turn] = []
    var title = ""
    var folder: String?
    var isCountedInParent = false

    private struct Usage: Decodable {
        struct Turn: Decodable {
            var turnId: String?
            var turnNumber: Int?
            /// 끝나지 않은 차례에는 없다.
            var endedAt: String?
            var inputTokens: Double?
            var outputTokens: Double?
            var cachedReadTokens: Double?
        }
        var turns: [Turn]
    }

    private struct Meta: Decodable {
        var title: String?
        var workspacePaths: [String]?
    }

    private struct Summary: Decodable {
        struct Info: Decodable { var cwd: String? }
        var info: Info?
        var generatedTitle: String?
        var sessionSummary: String?
        var sessionKind: String?
    }

    /// 한 차례의 양은 끝난 때에 쓴 것으로 센다. 차례 안의 시각은 기록에 없다.
    /// - Returns: 모양이 달라 읽지 못했으면 거짓. 그때는 앞의 값을 그대로 둔다.
    mutating func readUsage(_ data: Data, since cutoff: TimeInterval) -> Bool {
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data) else { return false }
        var found: [Turn] = []
        for turn in usage.turns {
            guard turn.turnId != nil || turn.turnNumber != nil else { return false }
            guard let ended = turn.endedAt else { continue }
            guard let at = LogTime.seconds(ended), let input = turn.inputTokens, let output = turn.outputTokens else { return false }
            guard at > cutoff else { continue }
            // 입력에는 캐시에서 읽은 것이, 출력에는 생각한 토큰이 이미 들어 있다.
            let cached = TokenCounts.sane(turn.cachedReadTokens ?? 0)
            let tokens = TokenCounts(input: max(0, TokenCounts.sane(input) - cached), cacheRead: cached,
                                     output: TokenCounts.sane(output))
            found.append(Turn(id: turn.turnId ?? ended, time: at, amount: TokenWeights.grok.amount(tokens)))
        }
        turns = found
        return true
    }

    /// - Returns: 읽지 못했으면 거짓. 앞의 제목을 그대로 두고 다음에 다시 읽는다.
    mutating func readMeta(_ data: Data) -> Bool {
        guard let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return false }
        title = TaskName.clean(meta.title ?? "")
        folder = meta.workspacePaths?.first
        return true
    }

    mutating func readSummary(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let summary = try? decoder.decode(Summary.self, from: data) else { return false }
        let titles = [summary.generatedTitle, summary.sessionSummary].map { TaskName.clean($0 ?? "") }
        title = titles.first { !$0.isEmpty } ?? ""
        folder = summary.info?.cwd
        isCountedInParent = summary.sessionKind == "subagent"
        return true
    }

    /// 대화 하나가 작업 하나다. 같은 차례가 다른 대화에 옮겨 적혀 있으면 먼저 만든 쪽에 한 번만 센다.
    static func tasks(_ logs: [(key: String, log: GrokLog)], by unit: TaskShareUnit = .tokens) -> [TaskAmount] {
        var seen: Set<String> = []
        return logs.filter { !$0.log.isCountedInParent }.map { key, log in
            var task = TaskAmount(key: key, name: log.title, amount: 0, lastUsed: 0)
            if task.name.isEmpty {
                let folder = TaskName.folder(log.folder)
                task.name = folder.map { "폴더 · \($0)" } ?? "제목 없는 작업"
                task.folder = folder == nil ? nil : log.folder
            }
            for turn in log.turns where seen.insert(turn.id).inserted {
                task.amount += unit == .requests ? 1 : turn.amount
                task.lastUsed = max(task.lastUsed, turn.time)
            }
            return task
        }
    }
}
