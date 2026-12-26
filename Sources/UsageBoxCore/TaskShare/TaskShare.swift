import Foundation

/// 작업(또는 폴더) 하나가 최근에 쓴 양. 이름은 메모리에만 두고 어디에도 적지 않는다.
struct TaskAmount: Equatable {
    /// 순위가 끝까지 같을 때 차례를 정하는 열쇠.
    var key: String
    var name: String
    /// 가중치를 준 토큰의 합. 비중을 내는 데만 쓴다.
    var amount: Double
    var lastUsed: TimeInterval
}

/// 화면에 보이는 한 줄.
public struct TaskShareRow: Sendable, Equatable {
    public var name: String
    /// 1…100. 보이는 줄의 합은 늘 100이다.
    public var percent: Int

    public init(name: String, percent: Int) {
        self.name = name
        self.percent = percent
    }
}

/// AI 하나의 작업별 비중.
public enum TaskShareState: Sendable, Equatable {
    /// 첫 계산이 끝나지 않았다.
    case calculating
    /// 최근 24시간의 기록이 없다.
    case empty
    /// 작업별로 나눌 자료가 없는 AI이거나 기록을 읽을 수 없다.
    case unavailable
    case ready([TaskShareRow])

    public var rows: [TaskShareRow] {
        if case .ready(let rows) = self { return rows }
        return []
    }

    /// 1위를 강조하나. 혼자이거나 2위보다 5%p 이상 앞설 때만.
    public var emphasizesFirst: Bool {
        guard let first = rows.first else { return false }
        return rows.count == 1 || first.percent - rows[1].percent >= 5
    }

    /// 목록 대신 보이는 한 줄. 목록이 있으면 nil.
    public var notice: String? {
        switch self {
        case .calculating: return "비중을 계산하고 있어요…"
        case .empty: return "이 맥에 사용 기록이 없어요."
        case .unavailable: return "작업별 자료가 없어요."
        case .ready: return nil
        }
    }
}

public enum TaskShareText {
    public static let menuTitle = "마우스를 올리면 작업별 비중 보기"
    public static let basis = "최근 24시간 · 이 맥의 기록으로 추정"

    /// 코덱스는 제목이 없어 폴더별로 합친다.
    public static func title(for item: UsageItem) -> String {
        "\(item.shortName)\(titleTail(for: item))"
    }

    public static func titleTail(for item: UsageItem) -> String {
        " 사용량 중 \(item.builtin == .codex ? "폴더" : "작업")별 비중"
    }

    /// 화면 읽기용 전체 설명: 작업별 비중 다음에 AI마다의 한도.
    public static func spoken(item: UsageItem, state: TaskShareState, model: BoxModel) -> String {
        var parts = [title(for: item), basis]
        if let notice = state.notice { parts.append(notice) }
        parts += state.rows.map { "\($0.name) \($0.percent)%" }
        for row in model.rows {
            for (period, reading) in [("주간", row.weekly), ("5시간", row.fiveHour)] {
                if let reading {
                    let percent = UsageMath.displayPercent(reading.usedPercent)
                    parts.append("\(row.item.shortName) \(period) 한도 \(percent)% 사용, 초기화 \(UsageText.resetTime(reading.resetsAt))")
                } else if period == "주간" {
                    parts.append("\(row.item.shortName) 주간 한도 \(row.isLoading ? "조회 중" : "값 없음")")
                }
            }
            if let issue = row.issue {
                parts.append(UsageText.note(issue: issue, lastSuccessAt: row.lastSuccessAt, hasValue: !row.hasNoValue))
            }
        }
        return parts.joined(separator: ". ")
    }
}

enum TaskShareRanking {
    /// 많이 쓴 차례. 같으면 최근에 쓴 것이 먼저다.
    /// 넷까지는 그대로, 다섯부터는 앞의 셋과 «기타 N개»로 줄인다.
    static func state(for tasks: [TaskAmount]) -> TaskShareState {
        let used = tasks.filter { $0.amount > 0 }.sorted {
            if $0.amount != $1.amount { return $0.amount > $1.amount }
            if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            return $0.key < $1.key
        }
        guard !used.isEmpty else { return .empty }
        var shown = used.map { (name: $0.name, amount: $0.amount) }
        if used.count > 4 {
            let rest = used.dropFirst(3)
            shown = shown.prefix(3) + [("기타 \(rest.count)개", rest.reduce(0) { $0 + $1.amount })]
        }
        let percents = wholePercents(shown.map(\.amount))
        return .ready(zip(shown, percents).map { TaskShareRow(name: $0.name, percent: $1) })
    }

    /// 합이 100인 정수 비율. 나머지가 큰 것부터 1씩 더하고, 조금이라도 쓴 것은 1 아래로 내리지 않는다.
    static func wholePercents(_ amounts: [Double]) -> [Int] {
        let total = amounts.reduce(0, +)
        guard total > 0 else { return amounts.map { _ in 0 } }
        let exact = amounts.map { $0 / total * 100 }
        var out = exact.map { max(1, Int($0)) }
        var left = 100 - out.reduce(0, +)
        let byRemainder = exact.indices.sorted {
            let a = exact[$0] - Double(out[$0]), b = exact[$1] - Double(out[$1])
            return a == b ? $0 < $1 : a > b
        }
        for i in byRemainder where left > 0 { out[i] += 1; left -= 1 }
        // 1로 올린 만큼 넘쳤으면 가장 큰 것에서 뺀다.
        while left < 0, let i = out.indices.max(by: { out[$0] < out[$1] }) { out[i] -= 1; left += 1 }
        return out
    }
}
