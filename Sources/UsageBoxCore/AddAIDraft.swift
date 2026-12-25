import Foundation

/// 추가 창의 입력에서 걸린 문제. 칸 테두리와 결과 영역에 그대로 쓴다.
public struct DraftProblem: Error, Equatable, Sendable {
    public var field: ProbeField
    public var message: String

    public init(field: ProbeField, message: String) {
        self.field = field
        self.message = message
    }
}

/// 따옴표로 묶은 인수를 허용하는 명령 쪼개기.
/// 셸의 연결(`;`, `&&`)·치환(`$(...)`)·입출력 전환(`>`, `|`)은 지원하지 않는다.
public enum ProbeCommand {

    /// 셸을 거치지 않고 쓸 수 있게 토막 낸다. 한 줄이 아니거나 따옴표가 안 닫히면 nil.
    public static func split(_ line: String) -> [String]? {
        guard !line.contains(where: { $0.isNewline }) else { return nil }
        var out: [String] = []
        var current = ""
        var started = false
        var quote: Character?

        for ch in line {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                started = true
                continue
            }
            if ch == " " || ch == "\t" {
                if started { out.append(current); current = ""; started = false }
                continue
            }
            current.append(ch)
            started = true
        }
        guard quote == nil else { return nil }
        if started { out.append(current) }
        return out.isEmpty ? nil : out
    }
}

/// «다른 AI 추가» 창의 입력. 검사는 모두 여기서 하고 화면은 결과만 그린다.
public struct AddAIDraft: Sendable, Equatable {
    public var name: String = ""
    /// 사용자가 직접 고친 글자. 비어 있으면 이름 첫 글자를 쓴다.
    public var letter: String = ""
    /// 글자를 직접 고쳤는지. 고쳤으면 이름을 바꿔도 유지한다.
    public var letterEdited: Bool = false
    /// 마크로 고른 앱. 글자를 편집하면 해제한다.
    public var appPath: String?
    public var command: String = ""
    public var weeklyPercentPath: String = ""
    public var weeklyResetPath: String = ""
    public var fiveHourPercentPath: String = ""
    public var fiveHourResetPath: String = ""
    public var meaning: PercentMeaning = .used

    public init() {}

    // MARK: - 마크

    /// 이름 첫 글자. 화면상 한 글자로 센다(조합 문자도 한 글자).
    public var suggestedLetter: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return String(first)
    }

    /// 실제로 쓸 글자. 직접 고쳤으면 그것, 아니면 이름 첫 글자.
    public var effectiveLetter: String {
        letterEdited ? letter : suggestedLetter
    }

    /// 미리보기에 보일 글자. 둘 다 비면 물음표.
    public var previewLetter: String {
        let one = effectiveLetter.first.map(String.init) ?? ""
        return one.isEmpty ? "?" : one
    }

    /// 저장할 때 쓸 대체 글자.
    ///
    /// 앱을 골랐으면 글자는 아이콘을 못 읽을 때의 대비일 뿐이라, 비어 있으면
    /// 이름 첫 글자를 쓴다. 두 글자 이상 쳤으면 첫 글자만 쓴다.
    public var letterToSave: String {
        if let c = effectiveLetter.first(where: { !$0.isWhitespace }) { return String(c) }
        return suggestedLetter.first.map(String.init) ?? ""
    }

    // MARK: - 검사

    /// 이름 길이는 화면상 글자 수로 센다.
    public var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 첫 번째 문제. 없으면 nil이고 시험을 허용한다.
    public func validate(isNameTaken: (String) -> Bool = { _ in false }) -> DraftProblem? {
        // 1. 이름
        let n = trimmedName
        if n.isEmpty {
            return DraftProblem(field: .name, message: "이름을 입력하세요")
        }
        if n.contains(where: { $0.isNewline || ($0.unicodeScalars.first.map { CharacterSet.controlCharacters.contains($0) } ?? false) }) {
            return DraftProblem(field: .name, message: "이름을 입력하세요")
        }
        if n.count > 20 {
            return DraftProblem(field: .name, message: "20글자 안으로 줄여 주세요")
        }
        if isNameTaken(n) {
            return DraftProblem(field: .name, message: "이미 쓰는 이름입니다")
        }

        // 2. 마크: 공백 없이 한 글자만.
        //    **앱을 골랐으면 글자를 보지 않는다.** 그때 글자는 아이콘을 못 읽을 때의
        //    대비일 뿐이고, 저장할 때 한 글자로 맞춘다(letterToSave).
        let mark = effectiveLetter
        if appPath == nil, mark.count != 1 || mark.contains(where: { $0.isWhitespace }) {
            return DraftProblem(field: .letter, message: "마크는 한 글자로 입력하세요")
        }

        // 3. 명령: 공백뿐인 값과 여러 줄을 거절한다.
        guard let tokens = ProbeCommand.split(command), let exe = tokens.first, !exe.isEmpty else {
            return DraftProblem(field: .command, message: "조회 명령을 한 줄로 입력하세요")
        }
        //    «지금 폴더»에 기대는 경로는 켠 자리에 따라 다른 파일이 되므로 받지 않는다.
        if ProbeRunner.isRelativePath(exe) {
            return DraftProblem(field: .command, message: ProbeRunner.relativePathNotice)
        }

        // 4. 자리
        if let p = pathProblem(weeklyPercentPath, field: .weeklyPercent, required: true) { return p }
        if let p = pathProblem(weeklyResetPath, field: .weeklyReset, required: false) { return p }
        if let p = pathProblem(fiveHourPercentPath, field: .fiveHourPercent, required: false) { return p }
        if let p = pathProblem(fiveHourResetPath, field: .fiveHourReset, required: false) { return p }

        if fiveHourPercentPath.trimmingCharacters(in: .whitespaces).isEmpty,
           !fiveHourResetPath.trimmingCharacters(in: .whitespaces).isEmpty {
            return DraftProblem(field: .fiveHourPercent, message: "5시간 비율 자리도 입력하세요")
        }
        return nil
    }

    private func pathProblem(_ path: String, field: ProbeField, required: Bool) -> DraftProblem? {
        let t = path.trimmingCharacters(in: .whitespaces)
        if t.isEmpty {
            return required ? DraftProblem(field: field, message: "주간 비율 자리를 입력하세요") : nil
        }
        do {
            _ = try CustomUsageParser.segments(t)
            return nil
        } catch let e as CustomProbeError {
            return DraftProblem(field: field, message: e.message)
        } catch {
            return DraftProblem(field: field, message: "자리를 확인하세요")
        }
    }

    // MARK: - 결과

    /// 검사를 지난 입력에서 조회 방법을 만든다.
    public func probe() -> CustomProbe? {
        guard let tokens = ProbeCommand.split(command), let exe = tokens.first else { return nil }
        func opt(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        guard let weekly = opt(weeklyPercentPath) else { return nil }
        return CustomProbe(
            executable: exe,
            arguments: Array(tokens.dropFirst()),
            weeklyPercentPath: weekly,
            weeklyResetPath: opt(weeklyResetPath),
            fiveHourPercentPath: opt(fiveHourPercentPath),
            fiveHourResetPath: opt(fiveHourResetPath),
            meaning: meaning
        )
    }

    /// 저장할 항목. 식별자는 겹치지 않게 새로 만든다.
    public func item(id: String) -> UsageItem? {
        guard let probe = probe() else { return nil }
        return UsageItem(
            id: id, name: trimmedName, letter: letterToSave,
            appPath: appPath, builtin: nil, probe: probe
        )
    }
}

/// 시험 결과를 결과 영역의 글로 바꾼다.
public enum ProbeResultText {

    /// 성공 줄: «주간 68% 남음 → 32% 사용 · 5시간 88% 남음 → 12% 사용».
    /// 쓴 양이면 변환 전 부분을 뺀다.
    public static func success(readings: [LimitReading], meaning: PercentMeaning) -> String {
        readings.compactMap { r -> String? in
            let 기간 = r.window == .weekly ? "주간" : "5시간"
            let 쓴양 = UsageMath.displayPercent(r.usedPercent)
            switch meaning {
            case .used:
                return "\(기간) \(쓴양)% 사용"
            case .remaining:
                let 남은양 = UsageMath.displayPercent(100 - r.usedPercent)
                return "\(기간) \(남은양)% 남음 → \(쓴양)% 사용"
            }
        }.joined(separator: " · ")
    }
}
