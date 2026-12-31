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

    /// `grok agent stdio`의 `_x.ai/billing` 응답 한 줄을 읽는다.
    /// 보기: {"id":2,"result":{"config":{"creditUsagePercent":61.5,"currentPeriod":
    ///        {"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2026-03-17T21:15:40.374+00:00"}}}}
    public static func parse(billingLine data: Data) throws -> [LimitReading] {
        let obj = try ParseSupport.json(data)

        if let err = obj["error"] as? [String: Any] {
            let msg = [err["message"], err["data"]].compactMap { $0 as? String }.joined(separator: " ")
            let signals = ["authentication required", "invalid or expired credentials"]
            if signals.contains(where: msg.lowercased().contains) || ParseSupport.looksLikeLoginRequired(msg) {
                throw UsageParseError.needsLogin
            }
            throw UsageParseError.badFormat("error")
        }

        guard let result = obj["result"] as? [String: Any], let config = result["config"] as? [String: Any] else {
            throw UsageParseError.missingField("result.config")
        }
        guard let used = ParseSupport.double(config["creditUsagePercent"]) else {
            throw UsageParseError.missingField("creditUsagePercent")
        }
        let pct = try ParseSupport.checkedPercent(used, field: "creditUsagePercent")

        guard let period = config["currentPeriod"] as? [String: Any], let type = period["type"] as? String else {
            throw UsageParseError.missingField("currentPeriod")
        }
        // 주간이 아닌 기간을 주간 칸에 넣지 않는다.
        guard type == "USAGE_PERIOD_TYPE_WEEKLY" else { throw UsageParseError.badFormat("currentPeriod.type") }

        let resets = (period["end"] as? String).flatMap { ParseSupport.date(fromISO: $0) }
        return [LimitReading(window: .weekly, usedPercent: pct, resetsAt: resets)]
    }

    static func window(for period: String) -> LimitWindow? {
        switch period.lowercased().replacingOccurrences(of: "-", with: "") {
        case "weekly", "week", "7d": return .weekly
        case "5h", "fivehour", "5hour", "session", "hourly5": return .fiveHour
        default: return nil
        }
    }
}
