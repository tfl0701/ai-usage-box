import XCTest
@testable import UsageBoxCore

/// 표본의 비율과 시각은 모두 지어낸 값이다.
private let 서울 = TimeZone(identifier: "Asia/Seoul")!

private func seoul(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = 서울
    var c = DateComponents()
    c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
    return cal.date(from: c)!
}

private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    var c = DateComponents()
    c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi; c.second = s
    return cal.date(from: c)!
}

// MARK: - Claude

final class ClaudeParserTests: XCTestCase {
    let now = seoul(2026, 3, 14, 19, 0)

    func testNormalWeeklyOnly() throws {
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current week (all models): 36% used · day 2 of 7 · resets Mar 19 at 4pm (Asia/Seoul)
        Current week (Opus): 11% used · resets Mar 19 at 4pm (Asia/Seoul)
        """
        let r = try ClaudeUsageParser.parse(resultText: text, now: now)
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[0].usedPercent, 36, accuracy: 0.001)
        XCTAssertEqual(r[0].resetsAt, seoul(2026, 3, 19, 16, 0))
    }

    func testModelSpecificLineIsNotUsedAsWeekly() throws {
        // «all models»가 아닌 괄호 줄만 있으면 주간 값이 없는 것으로 본다.
        let text = "Current week (Opus): 17% used · resets Mar 19 at 4pm (Asia/Seoul)"
        XCTAssertThrowsError(try ClaudeUsageParser.parse(resultText: text, now: now)) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("Current week"))
        }
    }

    func testSessionLineGivesFiveHour() throws {
        let text = """
        Current session: 58% used · resets Mar 14 at 9pm (Asia/Seoul)
        Current week (all models): 36% used · resets Mar 19 at 4pm (Asia/Seoul)
        """
        let r = try ClaudeUsageParser.parse(resultText: text, now: now)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[1].window, .fiveHour)
        XCTAssertEqual(r[1].usedPercent, 58, accuracy: 0.001)
        XCTAssertEqual(r[1].resetsAt, seoul(2026, 3, 14, 21, 0))
    }

    /// 5시간 줄이 없을 때 0%를 만들어 내지 않는다.
    func testNoSessionLineMeansNoFiveHourReading() throws {
        let text = "Current week (all models): 36% used · resets Mar 19 at 4pm (Asia/Seoul)"
        let r = try ClaudeUsageParser.parse(resultText: text, now: now)
        XCTAssertEqual(r.filter { $0.window == .fiveHour }.count, 0)
    }

    func testMissingWeeklyField() {
        let text = "You are currently using your subscription."
        XCTAssertThrowsError(try ClaudeUsageParser.parse(resultText: text, now: now)) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("Current week"))
        }
    }

    func testFormatChangedIsNotSilentlyZero() {
        // 숫자 자리가 글로 바뀌면 줄을 못 읽고 «칸 없음»이 된다. 0%가 되지 않는다.
        let text = "Current week (all models): unknown used · resets Mar 19 at 4pm (Asia/Seoul)"
        XCTAssertThrowsError(try ClaudeUsageParser.parse(resultText: text, now: now))
    }

    func testOutOfRange() {
        let text = "Current week (all models): 150% used · resets Mar 19 at 4pm (Asia/Seoul)"
        XCTAssertThrowsError(try ClaudeUsageParser.parse(resultText: text, now: now)) {
            XCTAssertEqual($0 as? UsageParseError, .outOfRange("Current week"))
        }
    }

    func testMissingResetTextKeepsReadingWithoutDate() throws {
        let text = "Current week (all models): 36% used"
        let r = try ClaudeUsageParser.parse(resultText: text, now: now)
        XCTAssertEqual(r.count, 1)
        XCTAssertNil(r[0].resetsAt)
    }

    /// 연도가 글에 없다. 12월 31일에 «Jan 3»는 다음 해다.
    func testYearRollover() throws {
        let yearEnd = seoul(2026, 12, 31, 10, 0)
        let text = "Current week (all models): 36% used · resets Jan 3 at 4pm (Asia/Seoul)"
        let r = try ClaudeUsageParser.parse(resultText: text, now: yearEnd)
        XCTAssertEqual(r[0].resetsAt, seoul(2027, 1, 3, 16, 0))
    }

    /// 1월 2일에 «Jan 4»는 같은 해다(앞 해로 넘어가지 않는다).
    func testNoRolloverInEarlyJanuary() throws {
        let newYear = seoul(2027, 1, 2, 10, 0)
        let text = "Current week (all models): 36% used · resets Jan 4 at 4pm (Asia/Seoul)"
        let r = try ClaudeUsageParser.parse(resultText: text, now: newYear)
        XCTAssertEqual(r[0].resetsAt, seoul(2027, 1, 4, 16, 0))
    }

    func testMidnightAndNoonAmPm() throws {
        let a = ClaudeUsageParser.resetDate(in: "· resets Mar 19 at 12am (Asia/Seoul)", now: now)
        XCTAssertEqual(a, seoul(2026, 3, 19, 0, 0))
        let b = ClaudeUsageParser.resetDate(in: "· resets Mar 19 at 12:30pm (Asia/Seoul)", now: now)
        XCTAssertEqual(b, seoul(2026, 3, 19, 12, 30))
    }

    func testCLIJSONWrapper() throws {
        let json = #"{"is_error":false,"result":"Current week (all models): 36% used · resets Mar 19 at 4pm (Asia/Seoul)","local_command":"usage"}"#
        let r = try ClaudeUsageParser.parse(cliJSON: Data(json.utf8), now: now)
        XCTAssertEqual(r[0].usedPercent, 36, accuracy: 0.001)
    }

    func testLoginRequiredIsDetectedOnlyWhenClear() {
        let json = #"{"is_error":true,"result":"Invalid API key · Please run /login"}"#
        XCTAssertThrowsError(try ClaudeUsageParser.parse(cliJSON: Data(json.utf8), now: now)) {
            XCTAssertEqual($0 as? UsageParseError, .needsLogin)
        }
        // 애매한 오류는 로그인 필요로 보지 않는다.
        let vague = #"{"is_error":true,"result":"something went wrong"}"#
        XCTAssertThrowsError(try ClaudeUsageParser.parse(cliJSON: Data(vague.utf8), now: now)) {
            XCTAssertEqual($0 as? UsageParseError, .badFormat("result"))
        }
    }
}

// MARK: - Codex

final class CodexParserTests: XCTestCase {
    func testNormal() throws {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":52,"windowDurationMins":10080,"resetsAt":1773657252},"secondary":null}}}"#
        let r = try CodexUsageParser.parse(responseLine: Data(json.utf8))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[0].usedPercent, 52, accuracy: 0.001)
        XCTAssertEqual(UsageText.resetTime(r[0].resetsAt, timeZone: 서울), "03/16 19:34")
    }

    /// 창 종류는 위치가 아니라 windowDurationMins로 가른다.
    func testWindowKindComesFromDurationNotSlot() throws {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":19,"windowDurationMins":300,"resetsAt":1773497400},"secondary":{"usedPercent":73,"windowDurationMins":10080,"resetsAt":1773657252}}}}"#
        let r = try CodexUsageParser.parse(responseLine: Data(json.utf8))
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].window, .fiveHour)
        XCTAssertEqual(r[1].window, .weekly)
    }

    func testMissingRateLimits() {
        let json = #"{"id":2,"result":{}}"#
        XCTAssertThrowsError(try CodexUsageParser.parse(responseLine: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("result.rateLimits"))
        }
    }

    func testMissingWeekly() {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":19,"windowDurationMins":300}}}}"#
        XCTAssertThrowsError(try CodexUsageParser.parse(responseLine: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("주간 한도"))
        }
    }

    func testMissingUsedPercent() {
        let json = #"{"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":10080}}}}"#
        XCTAssertThrowsError(try CodexUsageParser.parse(responseLine: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("rateLimits.primary.usedPercent"))
        }
    }

    func testErrorWithLoginSignal() {
        let json = #"{"id":2,"error":{"code":-32000,"message":"unauthorized: please sign in"}}"#
        XCTAssertThrowsError(try CodexUsageParser.parse(responseLine: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .needsLogin)
        }
    }

    func testBadJSON() {
        XCTAssertThrowsError(try CodexUsageParser.parse(responseLine: Data("not json".utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .badFormat("JSON"))
        }
    }
}

// MARK: - Grok

final class GrokParserTests: XCTestCase {
    func testNormal() throws {
        let json = #"{"status":"ok","plan":"Example","period":"weekly","usedPercent":61.50837219460853,"resetsAt":"2026-03-17T21:15:40Z"}"#
        let r = try GrokUsageParser.parse(json: Data(json.utf8))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[0].usedPercent, 61.50837219460853, accuracy: 0.0001)
        // 2026-03-17T21:15:40Z = 한국시간 03/18 06:15
        XCTAssertEqual(r[0].resetsAt, utc(2026, 3, 17, 21, 15, 40))
        XCTAssertEqual(UsageText.resetTime(r[0].resetsAt, timeZone: 서울), "03/18 06:15")
    }

    func testFailedStatus() {
        let json = #"{"status":"error","message":"service unavailable"}"#
        XCTAssertThrowsError(try GrokUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .badFormat("status"))
        }
    }

    func testLoginSignal() {
        let json = #"{"status":"error","message":"401 unauthorized"}"#
        XCTAssertThrowsError(try GrokUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .needsLogin)
        }
    }

    func testMissingUsedPercent() {
        let json = #"{"status":"ok","period":"weekly"}"#
        XCTAssertThrowsError(try GrokUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("usedPercent"))
        }
    }

    func testUnknownPeriodIsFormatChange() {
        let json = #"{"status":"ok","period":"fortnight","usedPercent":10}"#
        XCTAssertThrowsError(try GrokUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .badFormat("period"))
        }
    }

    func testOutOfRange() {
        let json = #"{"status":"ok","period":"weekly","usedPercent":120}"#
        XCTAssertThrowsError(try GrokUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .outOfRange("usedPercent"))
        }
    }

    func testBillingLine() throws {
        let json = #"{"jsonrpc":"2.0","id":2,"result":{"config":{"creditUsagePercent":61.5,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-03-10T21:15:40.374+00:00","end":"2026-03-17T21:15:40.374+00:00"},"prepaidBalance":{"val":0}},"subscription_tier":"Example"}}"#
        let r = try GrokUsageParser.parse(billingLine: Data(json.utf8))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[0].usedPercent, 61.5, accuracy: 0.0001)
        XCTAssertEqual(UsageText.resetTime(r[0].resetsAt, timeZone: 서울), "03/18 06:15")
    }

    func testBillingLineFailures() {
        let 보기: [(String, UsageParseError)] = [
            (#"{"id":2,"error":{"code":-32000,"message":"Authentication required"}}"#, .needsLogin),
            (#"{"id":2,"error":{"code":-32601,"message":"Method not found"}}"#, .badFormat("error")),
            (#"{"id":2,"result":{}}"#, .missingField("result.config")),
            (#"{"id":2,"result":{"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY"}}}}"#,
             .missingField("creditUsagePercent")),
            (#"{"id":2,"result":{"config":{"creditUsagePercent":10}}}"#, .missingField("currentPeriod")),
            (#"{"id":2,"result":{"config":{"creditUsagePercent":10,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_MONTHLY"}}}}"#,
             .badFormat("currentPeriod.type")),
            (#"{"id":2,"result":{"config":{"creditUsagePercent":120,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY"}}}}"#,
             .outOfRange("creditUsagePercent")),
        ]
        for (json, want) in 보기 {
            XCTAssertThrowsError(try GrokUsageParser.parse(billingLine: Data(json.utf8)), json) {
                XCTAssertEqual($0 as? UsageParseError, want, json)
            }
        }
    }
}

// MARK: - Gemini

final class GeminiParserTests: XCTestCase {
    private let normal = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.7638215904473126,"reset_time":"2026-03-20T05:42:16Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.5892473316058742,"reset_time":"2026-03-14T13:05:50Z"}]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":1},
        {"id":"3p-5h","window":"5h","remaining_fraction":1}]}]}}}
    """

    func testNormalConvertsRemainingToUsed() throws {
        let r = try GeminiUsageParser.parse(json: Data(normal.utf8))
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].window, .weekly)
        XCTAssertEqual(r[0].usedPercent, 23.61784095526874, accuracy: 0.0001)
        XCTAssertEqual(UsageMath.displayPercent(r[0].usedPercent), 24)
        XCTAssertEqual(r[1].window, .fiveHour)
        XCTAssertEqual(UsageMath.displayPercent(r[1].usedPercent), 41)
        XCTAssertEqual(r[0].resetsAt, utc(2026, 3, 20, 5, 42, 16))
    }

    func testMissingWeeklyBucket() {
        let json = #"{"status":"SUCCESS","command":{"data":{"groups":[{"buckets":[{"id":"gemini-5h","remaining_fraction":0.5}]}]}}}"#
        XCTAssertThrowsError(try GeminiUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("gemini-weekly"))
        }
    }

    func testMissingGroups() {
        let json = #"{"status":"SUCCESS","command":{"data":{}}}"#
        XCTAssertThrowsError(try GeminiUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("command.data.groups"))
        }
    }

    func testOutOfRangeFraction() {
        let json = #"{"status":"SUCCESS","command":{"data":{"groups":[{"buckets":[{"id":"gemini-weekly","remaining_fraction":1.5}]}]}}}"#
        XCTAssertThrowsError(try GeminiUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .outOfRange("gemini-weekly.remaining_fraction"))
        }
    }

    func testFailedStatus() {
        let json = #"{"status":"ERROR","response":"something broke"}"#
        XCTAssertThrowsError(try GeminiUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .badFormat("status"))
        }
    }

    func testMissingFractionField() {
        let json = #"{"status":"SUCCESS","command":{"data":{"groups":[{"buckets":[{"id":"gemini-weekly"}]}]}}}"#
        XCTAssertThrowsError(try GeminiUsageParser.parse(json: Data(json.utf8))) {
            XCTAssertEqual($0 as? UsageParseError, .missingField("gemini-weekly.remaining_fraction"))
        }
    }
}
