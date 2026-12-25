import Foundation

/// `claude -p "/usage" --output-format json` 의 `.result` 글을 읽는다.
///
/// 보기:
///   Current week (all models): 36% used · day 2 of 7 · resets Mar 19 at 4pm (Asia/Seoul)
///   Current session: 58% used · resets Mar 14 at 9pm (Asia/Seoul)
///
/// 연도가 없으므로 `now`를 기준으로 연도를 고른다.
/// 괄호 안 시간대가 있으면 그 시간대로 읽고, 없으면 `timeZone`(기본은 이 맥의 시간대)으로 읽는다.
public enum ClaudeUsageParser {

    public static func parse(cliJSON data: Data, now: Date, timeZone: TimeZone = .autoupdatingCurrent) throws -> [LimitReading] {
        let obj = try ParseSupport.json(data)
        let result = obj["result"] as? String ?? ""
        if (obj["is_error"] as? Bool) == true {
            if ParseSupport.looksLikeLoginRequired(result) { throw UsageParseError.needsLogin }
            throw UsageParseError.badFormat("result")
        }
        guard !result.isEmpty else { throw UsageParseError.missingField("result") }
        if ParseSupport.looksLikeLoginRequired(result) { throw UsageParseError.needsLogin }
        return try parse(resultText: result, now: now, timeZone: timeZone)
    }

    public static func parse(resultText: String, now: Date, timeZone: TimeZone = .autoupdatingCurrent) throws -> [LimitReading] {
        var out: [LimitReading] = []

        if let weekly = try weeklyLine(in: resultText) {
            let pct = try ParseSupport.checkedPercent(weekly.percent, field: "Current week")
            out.append(LimitReading(window: .weekly, usedPercent: pct, resetsAt: resetDate(in: weekly.rest, now: now, timeZone: timeZone)))
        } else {
            throw UsageParseError.missingField("Current week")
        }

        if let session = try sessionLine(in: resultText) {
            let pct = try ParseSupport.checkedPercent(session.percent, field: "Current session")
            out.append(LimitReading(window: .fiveHour, usedPercent: pct, resetsAt: resetDate(in: session.rest, now: now, timeZone: timeZone)))
        }

        return out
    }

    // MARK: - 줄 찾기

    private struct Hit { var percent: Double; var rest: String }

    private static let weeklyRE = try! NSRegularExpression(
        pattern: #"^[ \t]*Current week[ \t]*(?:\(([^)]*)\))?[ \t]*:[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*%[ \t]*used(.*)$"#,
        options: [.anchorsMatchLines, .caseInsensitive]
    )

    private static let sessionRE = try! NSRegularExpression(
        pattern: #"^[ \t]*Current session[ \t]*(?:\(([^)]*)\))?[ \t]*:[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*%[ \t]*used(.*)$"#,
        options: [.anchorsMatchLines, .caseInsensitive]
    )

    /// 주간 줄. 괄호가 있으면 «all models»만 쓴다(모델별 줄은 건너뛴다).
    private static func weeklyLine(in text: String) throws -> Hit? {
        let ns = text as NSString
        var fallback: Hit?
        for m in weeklyRE.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let paren = group(m, 1, ns)?.trimmingCharacters(in: .whitespaces).lowercased()
            guard let pctStr = group(m, 2, ns), let pct = Double(pctStr) else { continue }
            let rest = group(m, 3, ns) ?? ""
            let hit = Hit(percent: pct, rest: rest)
            if paren == nil { fallback = fallback ?? hit }
            else if paren == "all models" { return hit }
        }
        return fallback
    }

    private static func sessionLine(in text: String) throws -> Hit? {
        let ns = text as NSString
        for m in sessionRE.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let paren = group(m, 1, ns)?.trimmingCharacters(in: .whitespaces).lowercased()
            if let paren, paren != "all models" { continue }
            guard let pctStr = group(m, 2, ns), let pct = Double(pctStr) else { continue }
            return Hit(percent: pct, rest: group(m, 3, ns) ?? "")
        }
        return nil
    }

    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ ns: NSString) -> String? {
        let r = m.range(at: i)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    // MARK: - 초기화 시각

    private static let resetRE = try! NSRegularExpression(
        pattern: #"resets[ \t]+([A-Za-z]{3,9})[ \t]+([0-9]{1,2})(?:,?[ \t]+([0-9]{4}))?[ \t]+at[ \t]+([0-9]{1,2})(?::([0-9]{2}))?[ \t]*(am|pm)?[ \t]*(?:\(([^)]+)\))?"#,
        options: [.caseInsensitive]
    )

    private static let months = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
    ]

    /// 줄의 뒷부분에서 «resets Mar 19 at 4pm (Asia/Seoul)»을 읽는다. 없으면 nil(실패가 아니다).
    static func resetDate(in rest: String, now: Date, timeZone: TimeZone = .autoupdatingCurrent) -> Date? {
        let ns = rest as NSString
        guard let m = resetRE.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) else { return nil }
        guard let monName = group(m, 1, ns)?.lowercased(), monName.count >= 3 else { return nil }
        guard let month = months[String(monName.prefix(3))] else { return nil }
        guard let dayStr = group(m, 2, ns), let day = Int(dayStr), (1...31).contains(day) else { return nil }
        guard let hourStr = group(m, 4, ns), var hour = Int(hourStr) else { return nil }
        let minute = Int(group(m, 5, ns) ?? "0") ?? 0
        guard (0...59).contains(minute) else { return nil }
        if let ampm = group(m, 6, ns)?.lowercased() {
            guard (1...12).contains(hour) else { return nil }
            if ampm == "pm" && hour != 12 { hour += 12 }
            if ampm == "am" && hour == 12 { hour = 0 }
        } else {
            guard (0...23).contains(hour) else { return nil }
        }

        // 적힌 시간대를 알아볼 수 없으면 시각을 지어내지 않고 «시각 미확인»으로 둔다.
        var tz = timeZone
        if let name = group(m, 7, ns)?.trimmingCharacters(in: .whitespaces) {
            guard let named = TimeZone(identifier: name) ?? TimeZone(abbreviation: name) else { return nil }
            tz = named
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        // 글에 연도가 있으면 그대로 쓴다.
        if let yStr = group(m, 3, ns), let year = Int(yStr) {
            var c = DateComponents()
            c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
            return cal.date(from: c)
        }

        // 연도가 없다. 초기화 시각은 조회 시점의 앞날이므로, 지나간 지 이틀이 넘지 않는 첫 후보를 쓴다.
        let nowYear = cal.component(.year, from: now)
        let grace = now.addingTimeInterval(-2 * 86_400)
        var last: Date?
        for year in [nowYear - 1, nowYear, nowYear + 1] {
            var c = DateComponents()
            c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
            guard let d = cal.date(from: c) else { continue }
            if d >= grace { return d }
            last = d
        }
        return last
    }
}
