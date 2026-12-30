import XCTest
@testable import UsageBoxCore

/// 클로드 명령을 찾는 자리와, 로그인이 없을 때의 표시. 진짜 claude 대신 흉내 내는 스크립트로 시험한다.
final class ClaudeCollectorTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: - 찾는 자리

    private func 앱에든것(_ version: String, _ build: String) throws -> String {
        let dir = folder.appendingPathComponent(
            "Library/Application Support/Claude/claude-code/\(version)/\(build)/claude.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("claude")
        try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func test클로드앱에든것은새버전부터찾는다() throws {
        XCTAssertEqual(CollectorEnvironment.claudeAppTools(home: folder.path), [], "Claude 앱이 없어도 된다")

        let 옛것 = try 앱에든것("2.1.99", "aaaa")
        XCTAssertEqual(CollectorEnvironment.claudeAppTools(home: folder.path), [옛것])

        // Claude 앱이 올라가면 다음 조회부터 새것을 쓴다. 글자 차례로는 2.1.358이 2.1.99보다 앞이다.
        let 새것 = try 앱에든것("2.1.358", "bbbb")
        _ = try 앱에든것("tmp", "cccc")
        XCTAssertEqual(CollectorEnvironment.claudeAppTools(home: folder.path), [새것, 옛것])
    }

    func test따로설치한claude를먼저쓴다() {
        let 설치한것 = CollectorEnvironment.commonFolders().map { "\($0)/claude" }
        let paths = ClaudeCollector().executablePaths
        XCTAssertEqual(Array(paths.prefix(설치한것.count)), 설치한것)
        XCTAssertEqual(Array(paths.dropFirst(설치한것.count)), CollectorEnvironment.claudeAppTools())
    }

    // MARK: - 로그인

    private func 가짜클로드(result: String, status: String) throws -> ClaudeCollector {
        let url = folder.appendingPathComponent("claude")
        try """
        #!/bin/sh
        echo "$1 $2" >> '\(folder.path)/calls'
        if [ "$1" = auth ]; then
          \(status)
        fi
        printf '%s\\n' '{"is_error":false,"result":"\(result)"}'

        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return ClaudeCollector(executablePaths: [url.path])
    }

    private var 로그인을물었나: Bool {
        ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "").contains("auth status")
    }

    private let 비용만 = "Estimated cost: $0.0000"
    private let 로그아웃 = #"echo '{"loggedIn": false, "authMethod": "none"}'; exit 1"#

    func test한도가나오면로그인을묻지않는다() throws {
        let c = try 가짜클로드(result: "Current week (all models): 36% used", status: 로그아웃)
        XCTAssertEqual(c.collect(now: Date(), timeout: 10).readings?.first?.usedPercent, 36)
        XCTAssertFalse(로그인을물었나)
    }

    func test비용만나오고로그인이없으면로그인필요다() throws {
        let c = try 가짜클로드(result: 비용만, status: 로그아웃)
        XCTAssertEqual(c.collect(now: Date(), timeout: 10).failure, .needsLogin)
        XCTAssertTrue(로그인을물었나)
    }

    func test로그인이있거나알수없으면조회실패로둔다() throws {
        for status in [#"echo '{"loggedIn": true}'; exit 0"#, "echo 'unknown command' >&2; exit 1"] {
            let c = try 가짜클로드(result: 비용만, status: status)
            XCTAssertEqual(c.collect(now: Date(), timeout: 10).failure, .badOutput, status)
        }
    }
}
