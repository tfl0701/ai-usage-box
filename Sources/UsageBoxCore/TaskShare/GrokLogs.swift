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

    private struct Usage: Decodable {
        struct Turn: Decodable {
            var turnId: String
            var endedAt: String
            var inputTokens: Double
            var outputTokens: Double
            var cachedReadTokens: Double?
        }
        var turns: [Turn]
    }

    private struct Meta: Decodable {
        var title: String?
        var workspacePaths: [String]?
    }

    /// 한 차례의 양은 끝난 때에 쓴 것으로 센다. 차례 안의 시각은 기록에 없다.
    /// - Returns: 모양이 달라 읽지 못했으면 거짓. 그때는 앞의 값을 그대로 둔다.
    mutating func readUsage(_ data: Data, since cutoff: TimeInterval) -> Bool {
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data) else { return false }
        turns = usage.turns.compactMap { turn in
            guard let at = LogTime.seconds(turn.endedAt) else { return nil }
            guard at > cutoff else { return nil }
            // 입력에는 캐시에서 읽은 것이, 출력에는 생각한 토큰이 이미 들어 있다.
            let cached = TokenCounts.sane(turn.cachedReadTokens ?? 0)
            let tokens = TokenCounts(input: max(0, TokenCounts.sane(turn.inputTokens) - cached), cacheRead: cached,
                                     output: TokenCounts.sane(turn.outputTokens))
            return Turn(id: turn.turnId, time: at, amount: TokenWeights.grok.amount(tokens))
        }
        return true
    }

    mutating func readMeta(_ data: Data) {
        guard let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return }
        title = TaskName.clean(meta.title ?? "")
        folder = meta.workspacePaths?.first
    }

    /// 대화 하나가 작업 하나다. 같은 차례가 다른 대화에 옮겨 적혀 있으면 먼저 만든 쪽에 한 번만 센다.
    static func tasks(_ logs: [(key: String, log: GrokLog)]) -> [TaskAmount] {
        var seen: Set<String> = []
        return logs.map { key, log in
            var task = TaskAmount(key: key, name: log.title, amount: 0, lastUsed: 0)
            if task.name.isEmpty {
                let folder = TaskName.folder(log.folder)
                task.name = folder.map { "폴더 · \($0)" } ?? "제목 없는 작업"
                task.folder = folder == nil ? nil : log.folder
            }
            for turn in log.turns where seen.insert(turn.id).inserted {
                task.amount += turn.amount
                task.lastUsed = max(task.lastUsed, turn.time)
            }
            return task
        }
    }
}
