import Foundation

/// 값의 색 구간. 화면에 보이는 정수로 정해 숫자와 색이 어긋나지 않게 한다.
public enum UsageSeverity: Sendable, Equatable {
    case normal   // 0~79
    case warn     // 80~94
    case limit    // 95~100

    public static func of(displayPercent p: Int) -> UsageSeverity {
        if p >= 95 { return .limit }
        if p >= 80 { return .warn }
        return .normal
    }

    /// 값 앞에 «! »를 붙이는 구간인가.
    public var showsBang: Bool { self != .normal }
}

public enum UsageMath {
    /// 소수 입력은 0과 100 사이에서 정수 반올림 후 1~99로 제한한다.
    /// 0과 100은 실제로 0·100일 때만 나온다.
    public static func displayPercent(_ raw: Double) -> Int {
        if raw.isNaN { return 0 }
        if raw <= 0 { return 0 }
        if raw >= 100 { return 100 }
        var r = Int((raw).rounded())
        if r <= 0 { r = 1 }
        if r >= 100 { r = 99 }
        return r
    }

    /// 눈금 채움 폭. 전체 폭 × 사용률 / 100, 양수는 최소 2, 0은 채우지 않는다.
    public static func fillWidth(displayPercent p: Int, trackWidth: Double) -> Double {
        if p <= 0 { return 0 }
        return max(2, trackWidth * Double(p) / 100)
    }
}

public enum UsageText {
    /// MM/dd HH:mm, 24시간제, 앞자리 0 유지. 따로 주지 않으면 이 맥의 시간대로 적는다.
    public static func resetTime(_ date: Date?, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        guard let date else { return "시각 미확인" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "%02d/%02d %02d:%02d", c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// 안내 한 줄. 저장값이 있으면 «… · 마지막 조회 MM/dd HH:mm», 없으면 «… · 기록 없음».
    public static func note(issue: ProviderIssue, lastSuccessAt: Date?, hasValue: Bool,
                            timeZone: TimeZone = .autoupdatingCurrent) -> String {
        if hasValue, let lastSuccessAt {
            return "\(issue.label) · 마지막 조회 \(resetTime(lastSuccessAt, timeZone: timeZone))"
        }
        return "\(issue.label) · 기록 없음"
    }

    /// 값 칸의 숫자 부분. 문제 상태에서는 느낌표를 숨긴다.
    public static func valueText(displayPercent p: Int, muted: Bool) -> String {
        let severity = UsageSeverity.of(displayPercent: p)
        if !muted && severity.showsBang { return "! \(p)" }
        return "\(p)"
    }
}
