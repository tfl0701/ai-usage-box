import Foundation

/// `grok usage --json` 을 읽는다.
/// 보기: {"status":"ok","period":"weekly","usedPercent":61.5,"resetsAt":"2026-03-17T21:15:40Z"}
public enum GrokUsageParser {

    public static func parse(json data: Data) throws -> [LimitReading] {
        let obj = try ParseSupport.json(data)

        if let status = obj["status"] as? String, status.lowercased() != "ok" {
            let blob = [status, obj["error"] as? String, obj["message"] as? String]
                .compactMap { $0 }.joined(separator: " ")
            if ParseSupport.looksLikeLoginRequired(blob) { throw UsageParseError.needsLogin }
            throw UsageParseError.badFormat("status")
        }

        guard let used = ParseSupport.double(obj["usedPercent"]) else {
            throw UsageParseError.missingField("usedPercent")
        }
        let pct = try ParseSupport.checkedPercent(used, field: "usedPercent")

        guard let period = obj["period"] as? String else {
            throw UsageParseError.missingField("period")
        }
        guard let window = window(for: period) else {
            throw UsageParseError.badFormat("period")
        }

        var resets: Date?
        if let s = obj["resetsAt"] as? String { resets = ParseSupport.date(fromISO: s) }
        else if let n = ParseSupport.double(obj["resetsAt"]) { resets = ParseSupport.date(fromUnixSeconds: n) }

        return [LimitReading(window: window, usedPercent: pct, resetsAt: resets)]
    }

    static func window(for period: String) -> LimitWindow? {
        switch period.lowercased().replacingOccurrences(of: "-", with: "") {
        case "weekly", "week", "7d": return .weekly
        case "5h", "fivehour", "5hour", "session", "hourly5": return .fiveHour
        default: return nil
        }
    }
}
