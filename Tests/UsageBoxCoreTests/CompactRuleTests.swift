import XCTest
@testable import UsageBoxCore

/// 칸 하나에 주간과 5시간 중 어느 값을 보일지.
final class CompactRuleTests: XCTestCase {

    private func weekly(_ p: Double) -> LimitReading {
        LimitReading(window: .weekly, usedPercent: p, resetsAt: nil)
    }

    private func fiveHour(_ p: Double) -> LimitReading {
        LimitReading(window: .fiveHour, usedPercent: p, resetsAt: nil)
    }

    // MARK: - 고르기

    func test5시간이80아래면주간을그대로보인다() {
        let c = CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(41))
        XCTAssertEqual(c?.window, .weekly)
        XCTAssertEqual(c?.displayPercent, 24)
        XCTAssertEqual(c?.severity, .normal)
        XCTAssertEqual(c?.underlined, false)
    }

    func test5시간80이면5시간을노란색밑줄로() {
        let c = CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(80))
        XCTAssertEqual(c?.window, .fiveHour)
        XCTAssertEqual(c?.displayPercent, 80)
        XCTAssertEqual(c?.severity, .warn)
        XCTAssertEqual(c?.underlined, true)
    }

    func test5시간98이면5시간을빨간색밑줄로() {
        let c = CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(98))
        XCTAssertEqual(c?.window, .fiveHour)
        XCTAssertEqual(c?.displayPercent, 98)
        XCTAssertEqual(c?.severity, .limit)
        XCTAssertEqual(c?.underlined, true)
    }

    func test주간96이5시간95보다크면주간을밑줄없이() {
        let c = CompactRule.choose(weekly: weekly(96), fiveHour: fiveHour(95))
        XCTAssertEqual(c?.window, .weekly)
        XCTAssertEqual(c?.displayPercent, 96)
        XCTAssertEqual(c?.severity, .limit)
        XCTAssertEqual(c?.underlined, false)
    }

    func test두값이같으면주간을쓴다() {
        let c = CompactRule.choose(weekly: weekly(96), fiveHour: fiveHour(96))
        XCTAssertEqual(c?.window, .weekly)
        XCTAssertEqual(c?.underlined, false)
    }

    // MARK: - 경계

    func test5시간79는쓰지않는다() {
        let c = CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(79))
        XCTAssertEqual(c?.window, .weekly)
        XCTAssertEqual(c?.displayPercent, 24)
    }

    func test반올림뒤에판정한다() {
        // 79.6 → 80이라 쓰고, 79.4 → 79라 쓰지 않는다.
        XCTAssertEqual(CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(79.6))?.window, .fiveHour)
        XCTAssertEqual(CompactRule.choose(weekly: weekly(24), fiveHour: fiveHour(79.4))?.window, .weekly)
    }

    func test색경계는표시정수로가른다() {
        XCTAssertEqual(CompactRule.choose(weekly: weekly(79), fiveHour: nil)?.severity, .normal)
        XCTAssertEqual(CompactRule.choose(weekly: weekly(80), fiveHour: nil)?.severity, .warn)
        XCTAssertEqual(CompactRule.choose(weekly: weekly(94), fiveHour: nil)?.severity, .warn)
        XCTAssertEqual(CompactRule.choose(weekly: weekly(95), fiveHour: nil)?.severity, .limit)
        XCTAssertEqual(CompactRule.choose(weekly: weekly(100), fiveHour: nil)?.severity, .limit)
    }

    func test주간이없으면고를값이없다() {
        XCTAssertNil(CompactRule.choose(weekly: nil, fiveHour: fiveHour(98)))
    }

    func test합이나평균을쓰지않는다() {
        // 주간 60 + 5시간 50 = 110 같은 값이 나오면 안 된다.
        let c = CompactRule.choose(weekly: weekly(60), fiveHour: fiveHour(50))
        XCTAssertEqual(c?.displayPercent, 60)
    }

    // MARK: - 기호 우선순위

    private func row(
        weekly w: Double? = 17,
        fiveHour f: Double? = nil,
        issue: ProviderIssue? = nil,
        isLoading: Bool = false
    ) -> ItemRow {
        ItemRow(
            item: UsageItem(.gemini),
            weekly: w.map { weekly($0) },
            fiveHour: f.map { fiveHour($0) },
            issue: issue,
            lastSuccessAt: nil,
            isLoading: isLoading
        )
    }

    func test인증만료는자물쇠() {
        XCTAssertEqual(CompactRule.state(for: row(issue: .needsLogin)), .symbol(.lock))
    }

    func test남길값이없는요청실패는가위표() {
        XCTAssertEqual(CompactRule.state(for: row(issue: .queryFailed)), .symbol(.cross))
    }

    func test오래된값은시계() {
        XCTAssertEqual(CompactRule.state(for: row(issue: .staleValue)), .symbol(.clock))
    }

    func test첫조회중기록없음은점세개() {
        XCTAssertEqual(CompactRule.state(for: row(weekly: nil, isLoading: true)), .symbol(.dots))
    }

    func test조회중이어도값이있으면값을유지한다() {
        // «갱신 중에는 기존 표시를 유지한다»
        XCTAssertEqual(CompactRule.state(for: row(weekly: 42, isLoading: true)),
                       .value(CompactChoice(window: .weekly, displayPercent: 42, severity: .normal, underlined: false)))
    }

    func test오류가조회중보다앞선다() {
        // 위쪽 줄이 우선이므로 자물쇠가 이긴다.
        XCTAssertEqual(CompactRule.state(for: row(weekly: nil, issue: .needsLogin, isLoading: true)),
                       .symbol(.lock))
    }

    func test주간누락은값없이가위표() {
        XCTAssertEqual(CompactRule.state(for: row(weekly: nil, fiveHour: 30)), .symbol(.cross))
    }

    func test화면읽기문구() {
        XCTAssertEqual(
            CompactRule.accessibilityLabel(for: row(weekly: 24, fiveHour: 98)),
            "제미나이, 5시간, 98% 사용"
        )
        XCTAssertEqual(
            CompactRule.accessibilityLabel(for: row(issue: .needsLogin)),
            "제미나이, 로그인 필요"
        )
    }
}

/// 15분이 지나면 오래된 값으로 바뀌는지(StateMapper와 묶어서).
final class CompactStaleTests: XCTestCase {

    func test마지막성공15분뒤에시계가된다() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reading = LimitReading(window: .weekly, usedPercent: 17, resetsAt: nil)

        let fresh = ProviderState(readings: [reading], lastSuccessAt: now.addingTimeInterval(-14 * 60))
        let stale = ProviderState(readings: [reading], lastSuccessAt: now.addingTimeInterval(-15 * 60 - 1))

        let freshRow = StateMapper.row(item: UsageItem(.gemini), state: fresh, now: now, policy: .default)
        let staleRow = StateMapper.row(item: UsageItem(.gemini), state: stale, now: now, policy: .default)

        XCTAssertEqual(CompactRule.state(for: freshRow),
                       .value(CompactChoice(window: .weekly, displayPercent: 17, severity: .normal, underlined: false)))
        XCTAssertEqual(CompactRule.state(for: staleRow), .symbol(.clock))
    }
}

final class CompactLastValueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ readings: [LimitReading], _ failure: FailureKind) -> ItemRow {
        let state = ProviderState(readings: readings, lastSuccessAt: now.addingTimeInterval(-60 * 60), lastFailure: failure)
        return StateMapper.row(item: UsageItem(.grok), state: state, now: now, policy: .default)
    }

    private func reading(_ window: LimitWindow, _ percent: Double, resetsIn seconds: TimeInterval?) -> LimitReading {
        LimitReading(window: window, usedPercent: percent, resetsAt: seconds.map { now.addingTimeInterval($0) })
    }

    private func last(_ window: LimitWindow, _ percent: Int, _ severity: UsageSeverity, underlined: Bool) -> CompactState {
        .lastValue(CompactChoice(window: window, displayPercent: percent, severity: severity, underlined: underlined))
    }

    func test조회실패는마지막값을남긴다() {
        let failed = row([reading(.weekly, 6, resetsIn: 3600)], .badOutput)
        XCTAssertEqual(CompactRule.state(for: failed), last(.weekly, 6, .normal, underlined: false))
        XCTAssertEqual(CompactRule.accessibilityLabel(for: failed), "그록, 조회 실패, 주간, 마지막 값 6% 사용")
    }

    func test초기화시각을모르면마지막값을남긴다() {
        XCTAssertEqual(CompactRule.state(for: row([reading(.weekly, 6, resetsIn: nil)], .timedOut)),
                       last(.weekly, 6, .normal, underlined: false))
    }

    func test초기화시각이지난값은남기지않는다() {
        XCTAssertEqual(CompactRule.state(for: row([reading(.weekly, 6, resetsIn: 0)], .badOutput)), .symbol(.cross))
    }

    func test다섯시간값만초기화됐으면주간값을남긴다() {
        let weekly = reading(.weekly, 24, resetsIn: 3600)
        XCTAssertEqual(CompactRule.state(for: row([weekly, reading(.fiveHour, 98, resetsIn: 60)], .badOutput)),
                       last(.fiveHour, 98, .limit, underlined: true))
        XCTAssertEqual(CompactRule.state(for: row([weekly, reading(.fiveHour, 98, resetsIn: -60)], .badOutput)),
                       last(.weekly, 24, .normal, underlined: false))
    }

    func test로그인필요는마지막값이있어도자물쇠() {
        XCTAssertEqual(CompactRule.state(for: row([reading(.weekly, 6, resetsIn: 3600)], .needsLogin)), .symbol(.lock))
    }
}
