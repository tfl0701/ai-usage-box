import XCTest
@testable import UsageBoxCore

/// 시각은 쓰는 사람의 시간대로 보이고, 응답에 시간대가 적혀 있으면 그대로 읽는다.
final class TimeZoneTests: XCTestCase {
    private let 서울 = TimeZone(identifier: "Asia/Seoul")!
    private let 뉴욕 = TimeZone(identifier: "America/New_York")!
    private let 콜카타 = TimeZone(identifier: "Asia/Kolkata")!

    private func utc(_ iso: String) -> Date { ParseSupport.date(fromISO: iso)! }

    // MARK: - 보이기

    func test같은순간을시간대마다다르게적는다() {
        let t = utc("2026-03-20T05:42:16Z")
        XCTAssertEqual(UsageText.resetTime(t, timeZone: 서울), "03/20 14:42")
        XCTAssertEqual(UsageText.resetTime(t, timeZone: 뉴욕), "03/20 01:42")
        XCTAssertEqual(UsageText.resetTime(t, timeZone: 콜카타), "03/20 11:12", "30분 어긋난 시간대")
    }

    func test날짜가넘어가는시간대도맞게적는다() {
        let t = utc("2026-07-31T20:10:00Z")
        XCTAssertEqual(UsageText.resetTime(t, timeZone: 서울), "08/01 05:10")
        XCTAssertEqual(UsageText.resetTime(t, timeZone: 뉴욕), "07/31 16:10")
    }

    /// 뉴욕은 2026년 3월 8일 02:00에 서머타임이 시작해 01:59 다음이 03:00이다.
    func test서머타임이바뀌는순간을맞게적는다() {
        XCTAssertEqual(UsageText.resetTime(utc("2026-03-08T06:59:00Z"), timeZone: 뉴욕), "03/08 01:59")
        XCTAssertEqual(UsageText.resetTime(utc("2026-03-08T07:00:00Z"), timeZone: 뉴욕), "03/08 03:00")
        // 11월 1일에 끝난다. 같은 01:30이 두 번 온다.
        XCTAssertEqual(UsageText.resetTime(utc("2026-11-01T05:30:00Z"), timeZone: 뉴욕), "11/01 01:30")
        XCTAssertEqual(UsageText.resetTime(utc("2026-11-01T06:30:00Z"), timeZone: 뉴욕), "11/01 01:30")
    }

    func test안내줄도같은시간대로적는다() {
        XCTAssertEqual(
            UsageText.note(issue: .staleValue, lastSuccessAt: utc("2026-03-14T10:20:00Z"),
                           hasValue: true, timeZone: 뉴욕),
            "오래된 값 · 마지막 조회 03/14 06:20"
        )
    }

    /// 시간대를 주지 않으면 이 맥의 시간대를 쓴다.
    func test기본은이맥의시간대다() {
        let t = utc("2026-03-20T05:42:16Z")
        XCTAssertEqual(UsageText.resetTime(t), UsageText.resetTime(t, timeZone: .current))
        XCTAssertEqual(
            ClaudeUsageParser.resetDate(in: "resets Mar 19 at 4pm", now: t),
            ClaudeUsageParser.resetDate(in: "resets Mar 19 at 4pm", now: t, timeZone: .current)
        )
    }

    // MARK: - 읽기

    /// 응답에 적힌 시간대는 이 맥의 시간대와 상관없이 그대로 쓴다.
    func test적힌시간대가맥의시간대보다먼저다() {
        let now = utc("2026-03-14T10:00:00Z")
        for 맥 in [서울, 뉴욕, 콜카타] {
            XCTAssertEqual(
                ClaudeUsageParser.resetDate(in: "resets Mar 19 at 4pm (Asia/Seoul)", now: now, timeZone: 맥),
                utc("2026-03-19T07:00:00Z")
            )
            XCTAssertEqual(
                ClaudeUsageParser.resetDate(in: "resets Mar 19 at 4pm (America/New_York)", now: now, timeZone: 맥),
                utc("2026-03-19T20:00:00Z")
            )
            XCTAssertEqual(
                ClaudeUsageParser.resetDate(in: "resets Mar 19 at 4pm (UTC)", now: now, timeZone: 맥),
                utc("2026-03-19T16:00:00Z")
            )
        }
    }

    func test시간대가없으면이맥의시간대로읽는다() throws {
        let text = "Current week (all models): 36% used · resets Mar 19 at 4pm"
        let now = utc("2026-03-14T10:00:00Z")
        XCTAssertEqual(try ClaudeUsageParser.parse(resultText: text, now: now, timeZone: 서울).first?.resetsAt,
                       utc("2026-03-19T07:00:00Z"))
        XCTAssertEqual(try ClaudeUsageParser.parse(resultText: text, now: now, timeZone: 뉴욕).first?.resetsAt,
                       utc("2026-03-19T20:00:00Z"))
    }

    /// 같은 «오후 4시»도 서머타임 앞뒤로 UTC와의 차이가 다르다.
    func test서머타임앞뒤를맞게읽는다() {
        let now = utc("2026-03-05T12:00:00Z")
        XCTAssertEqual(ClaudeUsageParser.resetDate(in: "resets Mar 7 at 4pm (America/New_York)", now: now),
                       utc("2026-03-07T21:00:00Z"))
        XCTAssertEqual(ClaudeUsageParser.resetDate(in: "resets Mar 9 at 4pm (America/New_York)", now: now),
                       utc("2026-03-09T20:00:00Z"))
    }

    /// 알아볼 수 없는 시간대를 맥의 시간대로 때우면 틀린 시각이 된다. 비율은 그대로 쓴다.
    func test모르는시간대면시각을지어내지않는다() throws {
        let r = try ClaudeUsageParser.parse(
            resultText: "Current week (all models): 36% used · resets Mar 19 at 4pm (Nowhere/Land)",
            now: utc("2026-03-14T10:00:00Z"), timeZone: 서울
        )
        XCTAssertEqual(r.first?.usedPercent, 36)
        XCTAssertNil(r.first?.resetsAt)
    }

    func testISO시각의시간대차이를그대로읽는다() {
        XCTAssertEqual(ParseSupport.date(fromISO: "2026-03-20T14:42:16+09:00"), utc("2026-03-20T05:42:16Z"))
        XCTAssertEqual(ParseSupport.date(fromISO: "2026-03-20T01:42:16-04:00"), utc("2026-03-20T05:42:16Z"))
    }
}
