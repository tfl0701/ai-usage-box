import Foundation

/// `agy usage --json` 을 읽는다. `command.data.groups[].buckets[]`에서 id로 칸을 찾는다.
/// `remaining_fraction`은 «남은 양»이므로 1에서 뺀다.
///
/// 제미나이와 안티그래비티(클로드·GPT)가 **같은 응답**을 나눠 읽는다.
/// 그래서 둘 다 켜도 명령은 한 번만 돈다.
public enum AgyUsageParser {

    /// 제미나이 칸.
    public static let geminiWeekly = "gemini-weekly"
    public static let geminiFiveHour = "gemini-5h"
    /// 안티그래비티 안의 클로드·GPT 공용 칸.
    public static let antigravityWeekly = "3p-weekly"
    public static let antigravityFiveHour = "3p-5h"

    public static func parse(json data: Data, weeklyID: String, fiveHourID: String) throws -> [LimitReading] {
        let obj = try ParseSupport.json(data)

        if let status = obj["status"] as? String, status.uppercased() != "SUCCESS" {
            let blob = [status, obj["error"] as? String, obj["response"] as? String]
                .compactMap { $0 }.joined(separator: " ")
            if ParseSupport.looksLikeLoginRequired(blob) { throw UsageParseError.needsLogin }
            throw UsageParseError.badFormat("status")
        }

        guard let command = obj["command"] as? [String: Any],
              let payload = command["data"] as? [String: Any] else {
            throw UsageParseError.missingField("command.data")
        }
        guard let groups = payload["groups"] as? [[String: Any]] else {
            throw UsageParseError.missingField("command.data.groups")
        }

        var byID: [String: [String: Any]] = [:]
        for g in groups {
            for b in (g["buckets"] as? [[String: Any]] ?? []) {
                if let id = b["id"] as? String { byID[id] = b }
            }
        }

        guard let weeklyBucket = byID[weeklyID] else {
            throw UsageParseError.missingField(weeklyID)
        }
        var out = [try reading(from: weeklyBucket, id: weeklyID, window: .weekly)]
        if let fiveBucket = byID[fiveHourID] {
            out.append(try reading(from: fiveBucket, id: fiveHourID, window: .fiveHour))
        }
        return out
    }

    private static func reading(from bucket: [String: Any], id: String, window: LimitWindow) throws -> LimitReading {
        guard let remaining = ParseSupport.double(bucket["remaining_fraction"]) else {
            throw UsageParseError.missingField("\(id).remaining_fraction")
        }
        guard remaining.isFinite, remaining >= 0, remaining <= 1 else {
            throw UsageParseError.outOfRange("\(id).remaining_fraction")
        }
        let used = try ParseSupport.checkedPercent((1 - remaining) * 100, field: "\(id).remaining_fraction")
        let resets = (bucket["reset_time"] as? String).flatMap { ParseSupport.date(fromISO: $0) }
        return LimitReading(window: window, usedPercent: used, resetsAt: resets)
    }
}

/// 제미나이 칸만 읽는다.
public enum GeminiUsageParser {
    public static func parse(json data: Data) throws -> [LimitReading] {
        try AgyUsageParser.parse(
            json: data,
            weeklyID: AgyUsageParser.geminiWeekly,
            fiveHourID: AgyUsageParser.geminiFiveHour
        )
    }
}

/// 안티그래비티 안에서 클로드와 GPT가 함께 쓰는 한도만 읽는다.
public enum AntigravityUsageParser {
    public static func parse(json data: Data) throws -> [LimitReading] {
        try AgyUsageParser.parse(
            json: data,
            weeklyID: AgyUsageParser.antigravityWeekly,
            fiveHourID: AgyUsageParser.antigravityFiveHour
        )
    }
}
