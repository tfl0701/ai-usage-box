import XCTest
@testable import UsageBoxCore

/// «다른 AI 추가» 창의 입력 검사와 결과 글.
final class AddAIDraftTests: XCTestCase {

    /// 검사를 지나는 가장 단순한 입력.
    private func 바른초안() -> AddAIDraft {
        var d = AddAIDraft()
        d.name = "나래"
        d.command = "narae usage --json"
        d.weeklyPercentPath = "week.left"
        return d
    }

    // MARK: - 1. 이름

    func test이름이비면안내한다() {
        var d = 바른초안(); d.name = "   "
        XCTAssertEqual(d.validate()?.message, "이름을 입력하세요")
        XCTAssertEqual(d.validate()?.field, .name)
    }

    func test이름은20글자까지() {
        var d = 바른초안()
        d.name = String(repeating: "가", count: 20)
        XCTAssertNil(d.validate())
        d.name = String(repeating: "가", count: 21)
        XCTAssertEqual(d.validate()?.message, "20글자 안으로 줄여 주세요")
    }

    func test이름의앞뒤공백은빼고센다() {
        var d = 바른초안()
        d.name = "  " + String(repeating: "가", count: 20) + "  "
        XCTAssertNil(d.validate(), "앞뒤 공백을 빼면 20글자다")
    }

    func test줄바꿈이든이름은거절한다() {
        var d = 바른초안(); d.name = "나\n래"
        XCTAssertEqual(d.validate()?.field, .name)
    }

    func test이미쓰는이름은거절한다() {
        let d = 바른초안()
        XCTAssertEqual(d.validate(isNameTaken: { _ in true })?.message, "이미 쓰는 이름입니다")
        XCTAssertNil(d.validate(isNameTaken: { _ in false }))
    }

    // MARK: - 2. 마크

    func test마크는이름첫글자를제안한다() {
        var d = AddAIDraft(); d.name = "나래"
        XCTAssertEqual(d.suggestedLetter, "나")
        XCTAssertEqual(d.effectiveLetter, "나")
    }

    func test이름이비면미리보기는물음표() {
        XCTAssertEqual(AddAIDraft().previewLetter, "?")
    }

    func test직접고친글자는이름을바꿔도유지한다() {
        var d = AddAIDraft()
        d.name = "나래"
        d.letter = "N"
        d.letterEdited = true
        d.name = "솔"
        XCTAssertEqual(d.effectiveLetter, "N")
    }

    func test마크는한글자여야한다() {
        var d = 바른초안()
        d.letter = "나래"; d.letterEdited = true
        XCTAssertEqual(d.validate()?.message, "마크는 한 글자로 입력하세요")
        d.letter = " ";
        XCTAssertEqual(d.validate()?.field, .letter)
        d.letter = "나"
        XCTAssertNil(d.validate())
    }

    // MARK: - 3. 명령

    func test빈명령과여러줄은거절한다() {
        var d = 바른초안(); d.command = "   "
        XCTAssertEqual(d.validate()?.message, "조회 명령을 한 줄로 입력하세요")
        d.command = "narae usage\n--json"
        XCTAssertEqual(d.validate()?.field, .command)
    }

    func test따옴표로묶은인수는한덩이다() {
        XCTAssertEqual(ProbeCommand.split("myai usage --json"), ["myai", "usage", "--json"])
        XCTAssertEqual(ProbeCommand.split(#"myai --flag "두 낱말" x"#), ["myai", "--flag", "두 낱말", "x"])
        XCTAssertEqual(ProbeCommand.split("myai '' x"), ["myai", "", "x"])
        XCTAssertNil(ProbeCommand.split(#"myai "안 닫힘"#), "따옴표가 안 닫히면 거절한다")
        XCTAssertNil(ProbeCommand.split("   "))
    }

    func test셸기호는그냥인수로간다() {
        // 셸을 거치지 않으므로 연결·전환이 되지 않고 평범한 인수가 된다.
        XCTAssertEqual(ProbeCommand.split("myai usage; rm -rf /"),
                       ["myai", "usage;", "rm", "-rf", "/"])
        XCTAssertEqual(ProbeCommand.split("myai > out.json"), ["myai", ">", "out.json"])
    }

    func test명령을쪼개실행파일과인수로나눈다() {
        var d = 바른초안()
        d.command = #"myai usage --json --profile "일 계정""#
        let probe = d.probe()
        XCTAssertEqual(probe?.executable, "myai")
        XCTAssertEqual(probe?.arguments, ["usage", "--json", "--profile", "일 계정"])
    }

    // MARK: - 4. 자리

    func test주간비율자리는필수다() {
        var d = 바른초안(); d.weeklyPercentPath = ""
        XCTAssertEqual(d.validate()?.field, .weeklyPercent)
    }

    func test빈구간은점사이를안내한다() {
        var d = 바른초안(); d.weeklyPercentPath = "week..left"
        XCTAssertEqual(d.validate()?.message, "점 사이에 항목 이름을 입력하세요")
    }

    func test5시간시각만넣으면비율자리를묻는다() {
        var d = 바른초안(); d.fiveHourResetPath = "hour5.reset"
        XCTAssertEqual(d.validate()?.message, "5시간 비율 자리도 입력하세요")
        XCTAssertEqual(d.validate()?.field, .fiveHourPercent)
    }

    // MARK: - 결과 글

    func test남은양이면변환을함께보인다() {
        let readings = [
            LimitReading(window: .weekly, usedPercent: 32, resetsAt: nil),
            LimitReading(window: .fiveHour, usedPercent: 12, resetsAt: nil),
        ]
        XCTAssertEqual(
            ProbeResultText.success(readings: readings, meaning: .remaining),
            "주간 68% 남음 → 32% 사용 · 5시간 88% 남음 → 12% 사용"
        )
    }

    func test쓴양이면변환전부분을뺀다() {
        let readings = [LimitReading(window: .weekly, usedPercent: 32, resetsAt: nil)]
        XCTAssertEqual(ProbeResultText.success(readings: readings, meaning: .used), "주간 32% 사용")
    }
}

/// 직접 추가한 명령의 응답 읽기.
final class CustomUsageParserTests: XCTestCase {

    private func probe(
        weekly: String = "week.left", weeklyReset: String? = nil,
        five: String? = nil, fiveReset: String? = nil,
        meaning: PercentMeaning = .remaining
    ) -> CustomProbe {
        CustomProbe(
            executable: "myai", arguments: ["usage"],
            weeklyPercentPath: weekly, weeklyResetPath: weeklyReset,
            fiveHourPercentPath: five, fiveHourResetPath: fiveReset, meaning: meaning
        )
    }

    private func data(_ s: String) -> Data { Data(s.utf8) }

    func test남은양은100에서뺀다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"week":{"left":68}}"#), probe: probe()
        )
        XCTAssertEqual(r.first?.usedPercent, 32)
    }

    func test쓴양은그대로쓴다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"week":{"left":32}}"#), probe: probe(meaning: .used)
        )
        XCTAssertEqual(r.first?.usedPercent, 32)
    }

    func test배열은0부터세는숫자로찾는다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"limits":[{"left":68},{"left":10}]}"#),
            probe: probe(weekly: "limits.0.left")
        )
        XCTAssertEqual(r.first?.usedPercent, 32)
    }

    func test시각은적힌시간대로읽는다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"week":{"left":68,"reset":"2026-03-20T05:42:16Z"}}"#),
            probe: probe(weeklyReset: "week.reset")
        )
        XCTAssertEqual(r.first?.resetsAt, ParseSupport.date(fromISO: "2026-03-20T05:42:16Z"))
        XCTAssertEqual(UsageText.resetTime(r.first?.resetsAt, timeZone: TimeZone(identifier: "Asia/Seoul")!),
                       "03/20 14:42", "서울에서 보면 이 시각이다")
    }

    func test비워둔시각은시각미확인으로둔다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"week":{"left":68}}"#), probe: probe(weeklyReset: "week.reset")
        )
        XCTAssertNil(r.first?.resetsAt, "자리를 적었어도 값이 없으면 시각 미확인")
    }

    func test잘못된시각형식은실패다() {
        XCTAssertThrowsError(try CustomUsageParser.parse(
            json: data(#"{"week":{"left":68,"reset":"내일"}}"#),
            probe: probe(weeklyReset: "week.reset")
        )) { e in
            XCTAssertEqual(e as? CustomProbeError, .badResetFormat(.weekly))
            XCTAssertEqual((e as? CustomProbeError)?.message, "주간 초기화 시각의 형식을 확인하세요")
        }
    }

    func test문자열과참거짓비율은거절한다() {
        for body in [#"{"week":{"left":"68"}}"#, #"{"week":{"left":true}}"#, #"{"week":{"left":null}}"#] {
            XCTAssertThrowsError(try CustomUsageParser.parse(json: data(body), probe: probe()), body)
        }
    }

    func test범위를벗어난비율은거절한다() {
        XCTAssertThrowsError(try CustomUsageParser.parse(
            json: data(#"{"week":{"left":120}}"#), probe: probe()
        )) { e in
            XCTAssertEqual((e as? CustomProbeError)?.message, "주간 비율은 0~100 사이의 숫자여야 합니다")
        }
    }

    func test자리가없으면찾지못했다고한다() {
        XCTAssertThrowsError(try CustomUsageParser.parse(
            json: data(#"{"weekly":{"remaining":68}}"#), probe: probe()
        )) { e in
            XCTAssertEqual((e as? CustomProbeError)?.title, "주간 비율을 찾지 못했습니다")
            XCTAssertEqual((e as? CustomProbeError)?.field, .weeklyPercent)
        }
    }

    func testJSON이아니면형식을확인하라고한다() {
        XCTAssertThrowsError(try CustomUsageParser.parse(json: data("주간 32%"), probe: probe())) { e in
            XCTAssertEqual((e as? CustomProbeError)?.message, "결과가 JSON 형식인지 확인하세요")
        }
    }

    func test두기간에같은뜻을쓴다() throws {
        let r = try CustomUsageParser.parse(
            json: data(#"{"week":{"left":68},"hour5":{"left":88}}"#),
            probe: probe(five: "hour5.left")
        )
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(r[0].usedPercent, 32)
        XCTAssertEqual(r[1].usedPercent, 12)
    }
}

/// 가짜 스크립트로 실제 실행 경로까지 확인한다. 임시 폴더에만 만든다.
final class ProbeRunnerTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-probe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 실행 가능한 가짜 명령을 만든다.
    @discardableResult
    private func 가짜(_ name: String, _ body: String) throws -> String {
        let url = folder.appendingPathComponent(name)
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func test가짜명령의JSON을읽는다() throws {
        let path = try 가짜("ok", #"echo '{"week":{"left":68},"hour5":{"left":88}}'"#)
        let probe = CustomProbe(
            executable: path, arguments: [],
            weeklyPercentPath: "week.left", fiveHourPercentPath: "hour5.left", meaning: .remaining
        )
        guard case .success(let readings) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("성공이어야 한다")
        }
        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(readings[0].usedPercent, 32)
    }

    func test인수를그대로넘긴다() throws {
        // 인수를 그대로 비율로 쓰는 가짜 명령.
        let path = try 가짜("args", #"echo "{\"used\":$2}""#)
        let probe = CustomProbe(
            executable: path, arguments: ["--value", "42"],
            weeklyPercentPath: "used", meaning: .used
        )
        guard case .success(let readings) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("성공이어야 한다")
        }
        XCTAssertEqual(readings.first?.usedPercent, 42)
    }

    func test없는명령은실행하지못했다고한다() {
        let probe = CustomProbe(executable: folder.appendingPathComponent("없음").path,
                                arguments: [], weeklyPercentPath: "used")
        guard case .failure(let title, _, let field, let kind) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("실패여야 한다")
        }
        XCTAssertEqual(title, "명령을 실행하지 못했습니다")
        XCTAssertEqual(field, .command)
        XCTAssertEqual(kind, .notInstalled)
    }

    func test15초를넘기면중단하고응답이없다고한다() throws {
        let path = try 가짜("slow", "sleep 30")
        let probe = CustomProbe(executable: path, arguments: [], weeklyPercentPath: "used")
        let probe시작 = Date()
        guard case .failure(let title, _, _, let kind) = ProbeRunner.run(probe, timeout: 1) else {
            return XCTFail("실패여야 한다")
        }
        XCTAssertEqual(title, "응답이 없습니다")
        XCTAssertEqual(kind, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(probe시작), 10, "기한이 지나면 곧 끝나야 한다")
    }

    func test표준입력을닫아비밀번호를묻지않는다() throws {
        // 표준 입력을 읽으려 들면 곧바로 EOF가 나 빈 값이 된다.
        let path = try 가짜("asks", #"read answer; echo "{\"used\":21}""#)
        let probe = CustomProbe(executable: path, arguments: [], weeklyPercentPath: "used", meaning: .used)
        guard case .success(let readings) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("막히지 않고 끝나야 한다")
        }
        XCTAssertEqual(readings.first?.usedPercent, 21)
    }

    func test결과가비면JSON인지확인하라고한다() throws {
        let path = try 가짜("empty", "exit 0")
        let probe = CustomProbe(executable: path, arguments: [], weeklyPercentPath: "used")
        guard case .failure(_, let message, _, _) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("실패여야 한다")
        }
        XCTAssertEqual(message, "결과가 JSON 형식인지 확인하세요")
    }

    func test로그인문구는로그인필요로본다() throws {
        let path = try 가짜("login", "echo 'Error: you are not logged in' 1>&2; exit 1")
        let probe = CustomProbe(executable: path, arguments: [], weeklyPercentPath: "used")
        guard case .failure(_, _, _, let kind) = ProbeRunner.run(probe, timeout: 5) else {
            return XCTFail("실패여야 한다")
        }
        XCTAssertEqual(kind, .needsLogin)
    }

    func test이름만준명령은PATH에서찾는다() {
        XCTAssertNotNil(ProbeRunner.resolve("sh"), "/bin/sh는 기본 PATH에 있다")
        XCTAssertNil(ProbeRunner.resolve("이런명령은없다"))
        XCTAssertNil(ProbeRunner.resolve(""))
    }
}

/// 제미나이와 안티그래비티가 같은 응답을 나눠 읽는다.
final class AgyShareTests: XCTestCase {

    private let 응답 = Data("""
    {
      "status": "SUCCESS",
      "command": { "data": { "groups": [
        { "label": "Gemini Models", "buckets": [
          { "id": "gemini-weekly", "remaining_fraction": 0.72, "reset_time": "2026-03-20T05:42:16Z" },
          { "id": "gemini-5h", "remaining_fraction": 0.39 }
        ]},
        { "label": "Claude and GPT models", "buckets": [
          { "id": "3p-weekly", "remaining_fraction": 0.46 },
          { "id": "3p-5h", "remaining_fraction": 1 }
        ]}
      ]}}
    }
    """.utf8)

    func test제미나이칸만읽는다() throws {
        let r = try GeminiUsageParser.parse(json: 응답)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(UsageMath.displayPercent(r[0].usedPercent), 28)
        XCTAssertEqual(UsageMath.displayPercent(r[1].usedPercent), 61)
    }

    func test안티그래비티칸만읽는다() throws {
        let r = try AntigravityUsageParser.parse(json: 응답)
        XCTAssertEqual(r.count, 2)
        XCTAssertEqual(UsageMath.displayPercent(r[0].usedPercent), 54)
        XCTAssertEqual(r[1].usedPercent, 0)
        XCTAssertNil(r[0].resetsAt, "3p 칸에는 초기화 시각이 없다")
    }

    func test둘다켜면일거리는하나다() {
        let jobs = JobPlanner.jobs(for: [UsageItem(.gemini), UsageItem(.antigravity)])
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(Set(jobs[0].itemIDs), ["gemini", "antigravity"])
    }

    func test한쪽만켜면그쪽만읽는다() {
        let jobs = JobPlanner.jobs(for: [UsageItem(.antigravity)])
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(jobs[0].itemIDs, ["antigravity"])
    }

    func test둘다끄면agy일거리가없다() {
        let jobs = JobPlanner.jobs(for: [UsageItem(.claude), UsageItem(.grok)])
        XCTAssertEqual(jobs.count, 2)
        XCTAssertFalse(jobs.contains { $0.itemIDs.contains("gemini") || $0.itemIDs.contains("antigravity") })
    }

    func test직접추가한항목도일거리가된다() {
        let 나래 = UsageItem(id: "custom.1", name: "나래", letter: "나",
                            probe: CustomProbe(executable: "narae", arguments: [],
                                               weeklyPercentPath: "used"))
        let jobs = JobPlanner.jobs(for: [UsageItem(.claude), 나래])
        XCTAssertEqual(Set(jobs.flatMap(\.itemIDs)), ["claude", "custom.1"])
    }
}

/// 색은 한곳(BoxPalette)에서만 정한다. 배경 조절에 쓰는 셈은 BackgroundTests에 있다.
final class BoxPaletteTests: XCTestCase {

    func test16진수로적은색을그대로읽는다() {
        let c = BoxRGBA(hex: 0x172331)
        XCTAssertEqual(c.red, 0x17 / 255, accuracy: 0.0001)
        XCTAssertEqual(c.green, 0x23 / 255, accuracy: 0.0001)
        XCTAssertEqual(c.blue, 0x31 / 255, accuracy: 0.0001)
        XCTAssertEqual(c.alpha, 1)
        XCTAssertEqual(c.hex, 0x172331, "16진수로 되돌려도 같다")
    }

    func test불투명도만바꾼색을준다() {
        let c = BoxRGBA(hex: 0x07101F).withAlpha(0.25)
        XCTAssertEqual(c.alpha, 0.25)
        XCTAssertEqual(c.red, BoxRGBA(hex: 0x07101F).red)
        XCTAssertEqual(c.withAlpha(5).alpha, 1, "0~1 밖은 잘라낸다")
        XCTAssertEqual(c.withAlpha(-1).alpha, 0)
    }

    func test채널값은가장가까운정수로반올림한다() {
        // 0.5는 올린다.
        let c = BoxRGBA(red: 0.5 / 255, green: 1.5 / 255, blue: 2.5 / 255)
        XCTAssertEqual(c.bytes.r, 1)
        XCTAssertEqual(c.bytes.g, 2)
        XCTAssertEqual(c.bytes.b, 3)
    }

    func test그림자색은한곳에서만정한다() {
        XCTAssertEqual(BoxPalette.shadowColor.hex, 0x07101F)
    }
}

/// 추가 창 초안의 마크 칸.
final class DraftMarkTests: XCTestCase {

    private func draft(letter: String, app: String?, name: String = "나래") -> AddAIDraft {
        var d = AddAIDraft()
        d.name = name
        d.command = "/bin/echo usage"
        d.weeklyPercentPath = "weekly"
        d.letter = letter
        d.letterEdited = true
        d.appPath = app
        return d
    }

    /// 앱을 골랐으면 글자가 비어도 막지 않는다. 저장할 때 이름 첫 글자를 쓴다.
    /// 고치기 전에는 «마크는 한 글자로»로 막혀 앱만으로는 추가할 수 없었다.
    func test앱을골랐으면글자가비어도된다() {
        let d = draft(letter: "", app: "/Applications/Safari.app")
        XCTAssertNil(d.validate(), "앱이 있으면 통과해야 한다")
        XCTAssertEqual(d.letterToSave, "나", "비면 이름 첫 글자를 쓴다")
        XCTAssertEqual(d.item(id: "x")?.letter, "나")
    }

    /// 두 글자를 친 뒤 앱을 골라도 막히지 않는다. 저장하는 글자는 한 글자다.
    func test앱을골랐으면두글자여도된다() {
        let d = draft(letter: "별빛", app: "/Applications/Safari.app")
        XCTAssertNil(d.validate())
        XCTAssertEqual(d.item(id: "x")?.letter, "별")
    }

    /// 앱도 글자도 없으면 전처럼 막는다.
    func test앱도글자도없으면막는다() {
        let d = draft(letter: "", app: nil)
        XCTAssertEqual(d.validate()?.field, .letter)
    }

    /// 두 글자 이상은 막되, 한글 조합이 끊기지 않게 글자를 버리지는 않는다.
    func test두글자는막고값은그대로둔다() {
        let d = draft(letter: "나래", app: nil)
        XCTAssertEqual(d.validate()?.field, .letter)
        XCTAssertEqual(d.letter, "나래", "입력한 값은 그대로 남는다")
        XCTAssertEqual(d.previewLetter, "나", "미리보기는 첫 글자만 보인다")
    }

    /// 한 글자면 전처럼 통과한다.
    func test한글자는통과한다() {
        let d = draft(letter: "별", app: nil)
        XCTAssertNil(d.validate())
        XCTAssertEqual(d.letterToSave, "별")
    }
}
