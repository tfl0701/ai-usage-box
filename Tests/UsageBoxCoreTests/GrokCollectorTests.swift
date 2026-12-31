import XCTest
@testable import UsageBoxCore

/// 그록은 `usage --json`이 거절되면 `agent stdio`에 묻는다. 진짜 grok 대신 흉내 내는 스크립트로 시험한다.
final class GrokCollectorTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-grok-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// - Parameters:
    ///   - usage: `grok usage --json`이 할 일.
    ///   - answer: `_x.ai/billing`에 낼 줄. 비우면 답 없이 끝난다.
    private func 가짜그록(usage: String, answer: String = "") throws -> GrokCollector {
        let url = folder.appendingPathComponent("grok")
        try """
        #!/bin/sh
        echo "$*" >> '\(folder.path)/calls'
        if [ "$1" = usage ]; then
          \(usage)
        fi
        while IFS= read -r line; do
          case "$line" in
            *initialize*) echo '{"jsonrpc":"2.0","method":"note","params":{}}'; echo '{"jsonrpc":"2.0","id":1,"result":{}}' ;;
            *_x.ai/billing*) [ -n '\(answer)' ] || exit 1; echo '\(answer)' ;;
          esac
        done
        echo done >> '\(folder.path)/calls'

        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return GrokCollector(executablePaths: [url.path])
    }

    private var 부른것: [String] {
        ((try? String(contentsOf: folder.appendingPathComponent("calls"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private let 거절 = "echo \"Error: 'grok usage' can't show your plan's usage here yet. Run /usage inside grok instead.\" >&2; exit 1"
    private let 갱신막힘 = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32603,"message":"Internal error","data":"Billing service error: Invalid or expired credentials (auth_kind=bearer, reason=no auth context)"}}"#
    private let 답 = #"{"jsonrpc":"2.0","id":2,"result":{"config":{"creditUsagePercent":9.0,"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2026-03-17T21:15:40.374+00:00"}}}}"#

    func test명령이답하면그값을쓰고더묻지않는다() throws {
        let c = try 가짜그록(usage: #"echo '{"status":"ok","period":"weekly","usedPercent":21}'; exit 0"#, answer: 답)
        XCTAssertEqual(c.collect(now: Date(), timeout: 10).readings?.first?.usedPercent, 21)
        XCTAssertEqual(부른것, ["usage --json"])
    }

    func test명령이거절하면agent에물어본다() throws {
        let r = try 가짜그록(usage: 거절, answer: 답).collect(now: Date(), timeout: 10)
        XCTAssertEqual(r.readings?.map(\.window), [.weekly])
        XCTAssertEqual(r.readings?.first?.usedPercent, 9)
        XCTAssertNil(r.failure)
        XCTAssertEqual(부른것, ["usage --json", "agent stdio", "done"], "답을 받은 뒤 스스로 끝날 틈을 준다")
    }

    func test인사답을받기전에는사용량을묻지않는다() throws {
        let url = folder.appendingPathComponent("grok")
        try """
        #!/bin/sh
        [ "$1" = usage ] && exit 1
        read -r greeting
        if read -t 1 -r early; then
          echo '\(갱신막힘)'
          exit 0
        fi
        echo refreshed >> '\(folder.path)/calls'
        echo '{"jsonrpc":"2.0","id":1,"result":{}}'
        read -r question
        echo '\(답)'

        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let r = GrokCollector(executablePaths: [url.path]).collect(now: Date(), timeout: 10)
        XCTAssertEqual(r.readings?.first?.usedPercent, 9)
        XCTAssertEqual(부른것, ["refreshed"])
    }

    func test서버가로그인을갱신해주지않으면조회실패로둔다() throws {
        let r = try 가짜그록(usage: 거절, answer: 갱신막힘).collect(now: Date(), timeout: 10)
        XCTAssertEqual(r.failure?.issue, .queryFailed)
    }

    func test서버가사용량을내지못하면조회실패로둔다() throws {
        let 서버오류 = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32603,"message":"Internal error","data":"Billing service error: cursor billing: snapshot failed"}}"#
        let r = try 가짜그록(usage: 거절, answer: 서버오류).collect(now: Date(), timeout: 10)
        XCTAssertEqual(r.failure?.issue, .queryFailed)
    }

    func test로그인이없으면로그인필요로둔다() throws {
        let 답없음 = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"Authentication required","data":"Authentication required to fetch billing data"}}"#
        XCTAssertEqual(try 가짜그록(usage: 거절, answer: 답없음).collect(now: Date(), timeout: 10).failure, .needsLogin)
    }

    func test명령이로그인을알리면더묻지않는다() throws {
        let c = try 가짜그록(usage: "echo 'You are not logged in' >&2; exit 1", answer: 답)
        XCTAssertEqual(c.collect(now: Date(), timeout: 10).failure, .needsLogin)
        XCTAssertEqual(부른것, ["usage --json"])
    }

    func test둘다안되면조회실패로둔다() throws {
        let r = try 가짜그록(usage: 거절).collect(now: Date(), timeout: 10)
        XCTAssertEqual(r.failure, .exitFailure)
        XCTAssertNil(r.readings)
    }

    func test취소하면멈춤으로둔다() throws {
        let cancel = CommandCancel()
        cancel.cancel()
        XCTAssertTrue(try 가짜그록(usage: 거절, answer: 답).collect(now: Date(), timeout: 10, cancel: cancel).cancelled)
    }
}
