import Foundation

/// 추가 창의 입력 칸.
public enum ProbeField: String, Sendable, Equatable {
    case name, letter, command
    case weeklyPercent, weeklyReset, fiveHourPercent, fiveHourReset
}

/// 직접 추가 창에 그대로 보여 줄 수 있는 오류.
public enum CustomProbeError: Error, Equatable {
    case emptyPath
    case emptyPathSegment
    case fiveHourResetWithoutPercent
    case notJSON
    case percentNotFound(LimitWindow)
    case percentNotNumber(LimitWindow)
    case badResetFormat(LimitWindow)

    private static func label(_ w: LimitWindow) -> String { w == .weekly ? "주간" : "5시간" }

    /// 결과 영역의 제목.
    public var title: String {
        switch self {
        case .percentNotFound(let w): return "\(Self.label(w)) 비율을 찾지 못했습니다"
        case .notJSON: return "결과를 읽지 못했습니다"
        default: return "시험 실패"
        }
    }

    /// 결과 영역의 설명.
    public var message: String {
        switch self {
        case .emptyPath: return "자리를 입력하세요"
        case .emptyPathSegment: return "점 사이에 항목 이름을 입력하세요"
        case .fiveHourResetWithoutPercent: return "5시간 비율 자리도 입력하세요"
        case .notJSON: return "결과가 JSON 형식인지 확인하세요"
        case .percentNotFound(let w): return "\(Self.label(w)) 비율 자리를 확인한 뒤 다시 시험하세요."
        case .percentNotNumber(let w): return "\(Self.label(w)) 비율은 0~100 사이의 숫자여야 합니다"
        case .badResetFormat(let w): return "\(Self.label(w)) 초기화 시각의 형식을 확인하세요"
        }
    }

    /// 어느 칸이 잘못됐는지(테두리를 붉게 칠할 자리).
    public var field: ProbeField? {
        switch self {
        case .percentNotFound(let w), .percentNotNumber(let w):
            return w == .weekly ? .weeklyPercent : .fiveHourPercent
        case .badResetFormat(let w):
            return w == .weekly ? .weeklyReset : .fiveHourReset
        case .fiveHourResetWithoutPercent: return .fiveHourPercent
        case .emptyPath, .emptyPathSegment: return .weeklyPercent
        case .notJSON: return nil
        }
    }
}

/// 직접 추가한 AI의 응답을 읽는다.
///
/// 명령은 표준 출력으로 **JSON 객체 하나**를 돌려줘야 한다.
/// 자리는 점으로 구분한 키를 쓰고, 배열은 0부터 세는 숫자를 쓴다(`limits.0.left`).
/// 읽은 비율과 시각만 돌려주고 원문 출력은 저장하지 않는다.
public enum CustomUsageParser {

    // MARK: - 자리 찾기

    /// 점으로 나눈 자리. 빈 구간은 거절한다.
    public static func segments(_ path: String) throws -> [String] {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { throw CustomProbeError.emptyPath }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw CustomProbeError.emptyPathSegment
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// 자리에 있는 값을 꺼낸다. 없으면 nil.
    public static func value(at path: String, in root: Any) throws -> Any? {
        var here: Any? = root
        for key in try segments(path) {
            guard let step = here else { return nil }
            if let dict = step as? [String: Any] {
                here = dict[key]
            } else if let array = step as? [Any], let i = Int(key), i >= 0, i < array.count {
                here = array[i]
            } else {
                return nil
            }
        }
        if here is NSNull { return nil }   // NSNull은 «없음»으로 본다
        return here
    }

    // MARK: - 읽기

    /// 명령이 낸 JSON에서 값을 읽어 «쓴 양»으로 바꾼다.
    public static func parse(json data: Data, probe: CustomProbe) throws -> [LimitReading] {
        guard let root = try? JSONSerialization.jsonObject(with: data),
              root is [String: Any] || root is [Any] else {
            throw CustomProbeError.notJSON
        }

        var out: [LimitReading] = [
            try reading(
                window: .weekly, root: root,
                percentPath: probe.weeklyPercentPath, resetPath: probe.weeklyResetPath,
                meaning: probe.meaning
            )
        ]

        if let fivePercent = trimmedOrNil(probe.fiveHourPercentPath) {
            out.append(try reading(
                window: .fiveHour, root: root,
                percentPath: fivePercent, resetPath: probe.fiveHourResetPath,
                meaning: probe.meaning
            ))
        } else if trimmedOrNil(probe.fiveHourResetPath) != nil {
            // 시각만 넣고 비율을 비워 두면 읽을 수 없다.
            throw CustomProbeError.fiveHourResetWithoutPercent
        }
        return out
    }

    private static func reading(
        window: LimitWindow, root: Any,
        percentPath: String, resetPath: String?, meaning: PercentMeaning
    ) throws -> LimitReading {
        guard let raw = try value(at: percentPath, in: root) else {
            throw CustomProbeError.percentNotFound(window)
        }
        // 문자열·참거짓·빈 값은 거절한다. ParseSupport.double이 불리언을 막아 준다.
        guard !(raw is String), let number = ParseSupport.double(raw), number.isFinite,
              number >= 0, number <= 100 else {
            throw CustomProbeError.percentNotNumber(window)
        }
        let used = try ParseSupport.checkedPercent(meaning.toUsed(number), field: percentPath)

        var resets: Date?
        if let resetPath = trimmedOrNil(resetPath) {
            if let rawReset = try value(at: resetPath, in: root) {
                guard let text = rawReset as? String, let date = ParseSupport.date(fromISO: text) else {
                    throw CustomProbeError.badResetFormat(window)
                }
                resets = date
            }
            // 자리를 적었는데 값이 없으면 «시각 미확인»으로 둔다.
        }
        return LimitReading(window: window, usedPercent: used, resetsAt: resets)
    }

    private static func trimmedOrNil(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return t
    }
}
