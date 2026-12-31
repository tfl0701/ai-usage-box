import Foundation

/// 평소 칸에 그릴 기호.
public enum CompactSymbol: String, Sendable, Equatable {
    case lock     // 인증 만료 → 닫힌 자물쇠
    case cross    // 조회 실패인데 남겨 둘 숫자가 없음·주간 누락 → 가위표
    case clock    // 마지막 성공 후 15분 이상 → 시계
    case dots     // 첫 조회 중이고 기록 없음 → 가운데 점 세 개
}

/// 평소 칸에 고른 값.
public struct CompactChoice: Sendable, Equatable {
    public var window: LimitWindow
    public var displayPercent: Int
    public var severity: UsageSeverity
    /// 5시간 값을 대신 쓸 때만 참. 숫자와 % 전체 폭에 밑줄을 긋는다.
    public var underlined: Bool

    public init(window: LimitWindow, displayPercent: Int, severity: UsageSeverity, underlined: Bool) {
        self.window = window
        self.displayPercent = displayPercent
        self.severity = severity
        self.underlined = underlined
    }
}

/// 평소 칸 하나가 어떤 모습인지.
public enum CompactState: Sendable, Equatable {
    case value(CompactChoice)
    case lastValue(CompactChoice)
    case symbol(CompactSymbol)
}

public enum CompactRule {

    /// 칸 하나에 어느 값을 보일지. 주간이 기본. 5시간 값이 있고 80% 이상이면서 주간보다 클 때만 5시간을 대신 쓴다.
    /// 두 값의 합이나 평균은 쓰지 않는다. 판정은 표시 정수 기준이다.
    public static func choose(weekly: LimitReading?, fiveHour: LimitReading?) -> CompactChoice? {
        guard let weekly else { return nil }
        let w = UsageMath.displayPercent(weekly.usedPercent)

        if let fiveHour {
            let f = UsageMath.displayPercent(fiveHour.usedPercent)
            if f >= 80 && f > w {
                return CompactChoice(
                    window: .fiveHour,
                    displayPercent: f,
                    severity: .of(displayPercent: f),
                    underlined: true
                )
            }
        }
        return CompactChoice(
            window: .weekly,
            displayPercent: w,
            severity: .of(displayPercent: w),
            underlined: false
        )
    }

    /// 칸의 모습. 로그인 필요와 오래된 값은 숫자보다 기호를 먼저 보이고, 조회 실패는 마지막 숫자를 남긴다.
    public static func state(for row: ItemRow) -> CompactState {
        if let issue = row.issue {
            switch issue {
            case .needsLogin: return .symbol(.lock)
            case .queryFailed: return row.lastKnown.map(CompactState.lastValue) ?? .symbol(.cross)
            case .staleValue: return .symbol(.clock)
            }
        }
        if row.isLoading && row.hasNoValue { return .symbol(.dots) }
        if let choice = choose(weekly: row.weekly, fiveHour: row.fiveHour) { return .value(choice) }
        return .symbol(.cross)
    }

    /// 화면 읽기용. 접힌 칸은 고른 기간을 읽고, 오류면 회사명 다음에 상태를 먼저 읽는다.
    public static func accessibilityLabel(for row: ItemRow) -> String {
        let name = row.item.name
        switch state(for: row) {
        case .value(let choice):
            let period = choice.window == .weekly ? "주간" : "5시간"
            return "\(name), \(period), \(choice.displayPercent)% 사용"
        case .lastValue(let choice):
            let period = choice.window == .weekly ? "주간" : "5시간"
            return "\(name), 조회 실패, \(period), 마지막 값 \(choice.displayPercent)% 사용"
        case .symbol(let symbol):
            let label: String
            switch symbol {
            case .lock: label = "로그인 필요"
            case .cross: label = "조회 실패"
            case .clock: label = "오래된 값"
            case .dots: label = "조회 중"
            }
            return "\(name), \(label)"
        }
    }
}
