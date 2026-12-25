import Foundation

/// 파서가 내는 오류. 원문이나 계정 ID를 담지 않는다(칸 이름만).
public enum UsageParseError: Error, Equatable, CustomStringConvertible {
    case missingField(String)
    case badFormat(String)
    case outOfRange(String)
    case needsLogin

    public var description: String {
        switch self {
        case .missingField(let f): return "칸 없음: \(f)"
        case .badFormat(let f): return "형식 다름: \(f)"
        case .outOfRange(let f): return "범위 벗어남: \(f)"
        case .needsLogin: return "로그인 필요"
        }
    }

    public var failureKind: FailureKind {
        self == .needsLogin ? .needsLogin : .badOutput
    }
}

enum ParseSupport {
    /// 0...100 범위를 확인한다.
    static func checkedPercent(_ v: Double, field: String) throws -> Double {
        guard v.isFinite else { throw UsageParseError.badFormat(field) }
        guard v >= 0, v <= 100 else { throw UsageParseError.outOfRange(field) }
        return v
    }

    /// ISO8601 문자열 또는 유닉스 초를 Date로.
    static func date(fromISO s: String) -> Date? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime]
        if let d = f1.date(from: trimmed) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f2.date(from: trimmed) { return d }
        return nil
    }

    static func date(fromUnixSeconds v: Double) -> Date? {
        guard v.isFinite, v > 0 else { return nil }
        return Date(timeIntervalSince1970: v)
    }

    static func json(_ data: Data) throws -> [String: Any] {
        guard let any = try? JSONSerialization.jsonObject(with: data),
              let obj = any as? [String: Any] else {
            throw UsageParseError.badFormat("JSON")
        }
        return obj
    }

    static func double(_ any: Any?) -> Double? {
        // JSON의 true/false는 숫자가 아니다. NSNumber로 넘어와 1.0·0.0이 되지 않게 먼저 막는다.
        // `any is Bool`은 쓸 수 없다. JSON의 숫자 1·0도 NSNumber라 Bool로 다리 놓여 참이 된다.
        // CFBoolean인지만 봐야 true/false와 1/0을 가른다.
        if let n = any as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }

        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    /// 숫자 401은 **HTTP 상태임이 분명한 꼴**만 인정한다.
    /// 정상 응답에 «Last 24h · 9401 requests» 같은 숫자가 섞여 들어오므로
    /// 그냥 "401"이 들어 있는지로 보면 로그인 필요로 오판한다.
    private static let http401RE = try! NSRegularExpression(
        pattern: #"(?<![0-9])401(?![0-9])[ \t]*(?:unauthorized|error)"#
            + #"|http(?:/[0-9.]+)?(?:[ \t]+status)?[ \t]*[:=]?[ \t]*(?<![0-9])401(?![0-9])"#
            + #"|(?:status(?:[ \t]+code)?|code|error)[ \t]*[:=]?[ \t]*(?<![0-9])401(?![0-9])"#
            + #"|[\(\[][ \t]*401[ \t]*[\)\]]"#,
        options: [.caseInsensitive]
    )

    static func mentionsHTTP401(_ text: String) -> Bool {
        let ns = text as NSString
        return http401RE.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// 출력에서 로그인 풀림이 «확실할 때만» 참. 애매하면 거짓(= 조회 실패로 둔다).
    static func looksLikeLoginRequired(_ text: String) -> Bool {
        let t = text.lowercased()
        let signals = [
            "please run /login",
            "run `claude /login`",
            "not logged in",
            "no credentials found",
            "invalid api key",
            "authentication_error",
            "unauthorized",
            "oauth token has expired",
            "token expired",
            "session expired",
            "please sign in",
            "please log in",
            "re-authenticate",
            "login required",
        ]
        if signals.contains(where: { t.contains($0) }) { return true }
        return mentionsHTTP401(text)
    }
}
