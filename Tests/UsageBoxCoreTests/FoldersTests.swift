import XCTest
@testable import UsageBoxCore

/// 보관 폴더, 명령을 찾는 폴더, 명령을 돌리는 폴더.
final class FoldersTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-folders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: - 보관 폴더

    func test번들ID마다보관폴더가다르다() {
        let 정식 = AppPaths.folderName(bundleID: "io.github.tfl0701.usagebox")
        let 시험판 = AppPaths.folderName(bundleID: "io.github.tfl0701.usagebox.test")
        let 없음 = AppPaths.folderName(bundleID: nil)
        XCTAssertEqual(정식, "io.github.tfl0701.usagebox")
        XCTAssertEqual(Set([정식, 시험판, 없음]).count, 3, "셋이 서로 섞이면 안 된다")
        XCTAssertEqual(AppPaths.folderName(bundleID: ""), 없음)
        XCTAssertFalse(AppPaths.folderName(bundleID: "a/b").contains("/"), "폴더 하나로만 쓴다")
        for id in [".", "..", ".a", "a.", "a..b", "a/../b"] {
            XCTAssertEqual(AppPaths.folderName(bundleID: id), 없음, "\(id): 다른 폴더를 가리킬 수 있다")
        }
    }

    func test앱묶음일때만번들ID를쓴다() throws {
        XCTAssertNil(AppPaths.appBundleID(), "swift test는 앱 묶음이 아니다")
        XCTAssertEqual(AppPaths.supportDirectory.lastPathComponent, AppPaths.unbundledFolder)

        let app = folder.appendingPathComponent("Sample.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "example.sample"], format: .xml, options: 0
        )
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertEqual(AppPaths.appBundleID(try XCTUnwrap(Bundle(url: app))), "example.sample")
    }

    func test상태파일과중립폴더는보관폴더안에있다() {
        let root = AppPaths.supportDirectory.path + "/"
        XCTAssertTrue(AppPaths.stateFile.path.hasPrefix(root))
        XCTAssertTrue(CollectorEnvironment.neutralDirectory().hasPrefix(root))
    }

    // MARK: - 명령을 찾는 폴더

    func test네도구가같은공통폴더를찾는다() {
        let home = CollectorEnvironment.home
        let 찾는곳: [(String, [String])] = [
            ("claude", ClaudeCollector().executablePaths),
            ("codex", CodexCollector().executablePaths),
            ("grok", GrokCollector().executablePaths),
            ("agy", AgyJob(wants: []).executablePaths),
        ]
        for (name, paths) in 찾는곳 {
            for dir in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] {
                XCTAssertTrue(paths.contains("\(dir)/\(name)"), "\(name)을 \(dir)에서도 찾아야 한다")
            }
        }
    }

    func test도구만의자리도계속찾는다() {
        XCTAssertEqual(CodexCollector().executablePaths.first,
                       "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
        XCTAssertTrue(GrokCollector().executablePaths.contains("\(CollectorEnvironment.home)/.grok/bin/grok"))
    }

    /// 앱만 설치한 사람도 따로 할 일 없이 쓰게 한다. 앱은 두 응용 프로그램 폴더 어디에나 둘 수 있다.
    func test맥앱에든도구를두응용프로그램폴더에서찾는다() {
        let 폴더들 = ["/Applications", "\(CollectorEnvironment.home)/Applications"]
        for dir in 폴더들 {
            XCTAssertTrue(AgyJob(wants: []).executablePaths.contains("\(dir)/Gemini.app/Contents/Helpers/agy"), dir)
            XCTAssertTrue(CodexCollector().executablePaths
                .contains("\(dir)/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"), dir)
        }
    }

    /// 따로 설치한 agy를 쓰던 사람의 도구가 앱에 든 것으로 바뀌면 안 된다.
    func test따로설치한agy를앱에든것보다먼저쓴다() throws {
        let paths = AgyJob(wants: []).executablePaths
        let 설치한것 = CollectorEnvironment.commonFolders().map { "\($0)/agy" }
        XCTAssertEqual(Array(paths.prefix(설치한것.count)), 설치한것)
        XCTAssertTrue(paths.dropFirst(설치한것.count).allSatisfy { $0.contains("/Gemini.app/") })

        let 앱에든것 = try 가짜("bundled")
        let 없는것 = folder.appendingPathComponent("none").path
        XCTAssertEqual(CollectorEnvironment.firstExecutable([없는것, 앱에든것]), 앱에든것,
                       "따로 설치한 것이 없으면 앱에 든 것을 쓴다")
    }

    func test이름만준명령도같은폴더부터찾는다() {
        let path = CollectorEnvironment.base()["PATH"] ?? ""
        XCTAssertEqual(path.split(separator: ":").prefix(3).map(String.init),
                       CollectorEnvironment.commonFolders())
    }

    // MARK: - 직접 추가한 명령의 경로

    /// 제 폴더를 적어 두고 정상 JSON을 내는 가짜 명령.
    private func 가짜(_ name: String, output: String = #"{"used":21}"#) throws -> String {
        let url = folder.appendingPathComponent(name)
        try """
        #!/bin/sh
        pwd -P > '\(folder.path)/\(name).pwd'
        echo '\(output)'

        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func test상대경로는거절하고전체경로를안내한다() throws {
        _ = try 가짜("x")
        let 원래 = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(folder.path))
        defer { _ = FileManager.default.changeCurrentDirectoryPath(원래) }

        // 지금 폴더에 진짜로 실행할 수 있는 파일이 있어도 받지 않는다.
        for path in ["./x", "../\(folder.lastPathComponent)/x", "a/b", "~someone/x", ".", ".."] {
            XCTAssertNil(ProbeRunner.resolve(path), path)

            var d = AddAIDraft()
            d.name = "나래"; d.command = "\(path) usage"; d.weeklyPercentPath = "used"
            XCTAssertEqual(d.validate()?.field, .command, path)
            XCTAssertTrue(d.validate()?.message.contains("/로 시작하는 전체 경로") ?? false, path)

            // 설정에 이미 들어 있던 것도 돌리지 않는다.
            let probe = CustomProbe(executable: path, arguments: [], weeklyPercentPath: "used")
            guard case .failure(_, let message, let field, _) = ProbeRunner.run(probe, timeout: 5) else {
                return XCTFail("돌리면 안 된다: \(path)")
            }
            XCTAssertTrue(message.contains("/로 시작하는 전체 경로"), path)
            XCTAssertEqual(field, .command)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: "\(folder.path)/x.pwd"), "한 번도 돌지 않아야 한다")
    }

    func test전체경로와홈경로와이름은받는다() throws {
        let path = try 가짜("x")
        XCTAssertEqual(ProbeRunner.resolve(path), path)
        XCTAssertEqual(ProbeRunner.resolve("~/x", home: folder.path), path)
        XCTAssertNotNil(ProbeRunner.resolve("sh"))
        for command in [path, "~/bin/x", "x"] {
            var d = AddAIDraft()
            d.name = "나래"; d.command = command; d.weeklyPercentPath = "used"
            XCTAssertNil(d.validate(), command)
        }
    }

    /// 폴더도 «실행 가능»으로 나온다. 같은 이름의 폴더에 막혀 뒤의 진짜 명령을 놓치면 안 된다.
    func test폴더는명령으로치지않는다() throws {
        let 폴더 = folder.appendingPathComponent("tool").path
        try FileManager.default.createDirectory(atPath: 폴더, withIntermediateDirectories: true)
        let 진짜 = try 가짜("real")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: 폴더), "폴더도 실행 가능으로 나오는 조건이어야 한다")
        XCTAssertEqual(CollectorEnvironment.firstExecutable([폴더, 진짜]), 진짜)
        XCTAssertNil(ProbeRunner.resolve(폴더))
        XCTAssertNil(ProbeRunner.resolve("~/tool", home: folder.path))
        XCTAssertNil(ProbeRunner.resolve("~/", home: folder.path))
    }

    func test안내는홈경로도받는다고알린다() {
        XCTAssertTrue(ProbeRunner.relativePathNotice.contains("~/"))
    }

    // MARK: - 마크로 쓸 앱

    func test네앱의아이콘을두응용프로그램폴더에서찾는다() {
        let 앱: [(Provider, String)] = [(.gemini, "Gemini.app"), (.claude, "Claude.app"),
                                       (.codex, "ChatGPT.app"), (.grok, "Grok.app")]
        for (provider, name) in 앱 {
            let 공용 = "/Applications/\(name)", 개인 = "/h/Applications/\(name)"
            XCTAssertEqual(provider.markAppPath(home: "/h", exists: { $0 == 공용 }), 공용)
            XCTAssertEqual(provider.markAppPath(home: "/h", exists: { $0 == 개인 }), 개인)
        }
        XCTAssertNil(Provider.antigravity.markAppPath(home: "/h", exists: { _ in true }))
    }

    // MARK: - 명령을 돌리는 폴더

    func test모든조회를중립폴더에서돌린다() throws {
        let 중립 = URL(fileURLWithPath: CollectorEnvironment.neutralDirectory()).resolvingSymlinksInPath().path
        func 돈곳(_ name: String) -> String? {
            (try? String(contentsOfFile: "\(folder.path)/\(name).pwd", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let now = Date()

        _ = ClaudeCollector(executablePaths: [try 가짜("claude")]).collect(now: now, timeout: 10)
        _ = CodexCollector(executablePaths: [try 가짜("codex")]).collect(now: now, timeout: 10)
        _ = GrokCollector(executablePaths: [try 가짜("grok")]).collect(now: now, timeout: 10)
        var agy = AgyJob(wants: [("gemini", AgyUsageParser.geminiWeekly, AgyUsageParser.geminiFiveHour)])
        agy.executablePaths = [try 가짜("agy")]
        _ = agy.run(now: now, timeout: 10)
        _ = ProbeRunner.run(
            CustomProbe(executable: try 가짜("custom"), arguments: [], weeklyPercentPath: "used"), timeout: 10
        )

        for name in ["claude", "codex", "grok", "agy", "custom"] {
            XCTAssertEqual(돈곳(name), 중립, name)
        }
    }
}
