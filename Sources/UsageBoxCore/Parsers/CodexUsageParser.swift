import Foundation

/// `codex app-server`의 `account/rateLimits/read` 응답 한 줄을 읽는다.
/// 창 종류는 위치(primary/secondary)가 아니라 `windowDurationMins`로 가른다.
public enum CodexUsageParser {

    public static func parse(responseLine data: Data) throws -> [LimitReading] {
        let obj = try ParseSupport.json(data)

        if let err = obj["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? ""
            if ParseSupport.looksLikeLoginRequired(msg) { throw UsageParseError.needsLogin }
            throw UsageParseError.badFormat("error")
        }

        guard let result = obj["result"] as? [String: Any] else {
            throw UsageParseError.missingField("result")
        }
        guard let rate = result["rateLimits"] as? [String: Any] else {
            throw UsageParseError.missingField("result.rateLimits")
        }

        var out: [LimitReading] = []
        for key in ["primary", "secondary"] {
            guard let slot = rate[key] as? [String: Any] else { continue }
            guard let used = ParseSupport.double(slot["usedPercent"]) else {
                throw UsageParseError.missingField("rateLimits.\(key).usedPercent")
            }
            let pct = try ParseSupport.checkedPercent(used, field: "rateLimits.\(key).usedPercent")
            guard let mins = ParseSupport.double(slot["windowDurationMins"]) else {
                throw UsageParseError.missingField("rateLimits.\(key).windowDurationMins")
            }
            let window: LimitWindow = mins >= 1440 ? .weekly : .fiveHour
            let resets = ParseSupport.double(slot["resetsAt"]).flatMap { ParseSupport.date(fromUnixSeconds: $0) }
            out.append(LimitReading(window: window, usedPercent: pct, resetsAt: resets))
        }

        guard out.contains(where: { $0.window == .weekly }) else {
            throw UsageParseError.missingField("주간 한도")
        }
        return out
    }
}
