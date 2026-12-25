import XCTest
@testable import UsageBoxCore

/// 실패한 명령의 숫자를 정상값으로 쓰지 않는지, 로그인 안내를 알아보는지 시험한다.
final class ProbeFailureTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usagebox-probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func script(_ body: String) throws -> String {
        let path = folder.appendingPathComponent("fake.sh").path
        try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    private func probe(_ exe: String) -> CustomProbe {
        CustomProbe(executable: exe, arguments: [], weeklyPercentPath: "weekly", meaning: .used)
    }

    /// 실패로 끝난 명령이 그럴듯한 숫자를 내도 정상값으로 쓰지 않는다.
    /// 고치기 전에는 종료 코드를 안 봐서 0%가 정상값으로 들어갔다.
    func test실패한명령의숫자를쓰지않는다() throws {
        let exe = try script("echo '{\"weekly\": 0}'; exit 3")
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success(let readings):
            XCTFail("실패한 명령인데 성공으로 봤다: \(readings)")
        case .stopped:
            XCTFail("멈춤으로 보면 안 된다")
        case .failure(_, _, _, let kind):
            XCTAssertEqual(kind, .exitFailure)
        }
    }

    /// 종료 코드가 0이면 그대로 읽는다.
    func test정상명령은그대로읽는다() throws {
        let exe = try script("echo '{\"weekly\": 42}'")
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success(let readings):
            XCTAssertEqual(readings.first?.usedPercent, 42)
        case .stopped:
            XCTFail("멈춤으로 보면 안 된다")
        case .failure(let title, _, _, _):
            XCTFail("정상인데 실패로 봤다: \(title)")
        }
    }

    /// 로그인 안내가 stdout으로 나와도 «로그인 필요»로 본다.
    /// 고치기 전에는 stdout이 비었을 때만 봐서 «조회 실패»로 떨어졌다.
    func test로그인안내가stdout에있어도알아본다() throws {
        let exe = try script("echo '{\"error\":\"Unauthorized\"}'; exit 1")
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success: XCTFail("성공으로 보면 안 된다")
        case .stopped: XCTFail("멈춤으로 보면 안 된다")
        case .failure(_, _, _, let kind): XCTAssertEqual(kind, .needsLogin)
        }
    }

    /// 로그인 안내가 stderr로 나와도 마찬가지다(고치기 전에도 되던 길).
    func test로그인안내가stderr에있어도알아본다() throws {
        let exe = try script("echo 'not logged in' 1>&2; exit 1")
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success: XCTFail("성공으로 보면 안 된다")
        case .stopped: XCTFail("멈춤으로 보면 안 된다")
        case .failure(_, _, _, let kind): XCTAssertEqual(kind, .needsLogin)
        }
    }

    /// 쏟아내는 명령은 «출력이 너무 많습니다»로 끊는다.
    func test출력이너무많으면끊는다() throws {
        let exe = try script("head -c 12000000 /dev/zero | tr '\\0' 'a'")
        switch ProbeRunner.run(probe(exe), timeout: 20) {
        case .success: XCTFail("성공으로 보면 안 된다")
        case .stopped: XCTFail("멈춤으로 보면 안 된다")
        case .failure(let title, _, _, let kind):
            XCTAssertEqual(title, "출력이 너무 많습니다")
            XCTAssertEqual(kind, .badOutput)
        }
    }

    /// 시험 중 취소하면 그 자리에서 멈춘다.
    func test시험을취소하면멈춘다() throws {
        let exe = try script("sleep 30")
        let cancel = CommandCancel()
        var outcome: ProbeRunner.Outcome?
        let done = expectation(description: "끝남")
        DispatchQueue.global().async {
            outcome = ProbeRunner.run(self.probe(exe), timeout: 30, cancel: cancel)
            done.fulfill()
        }
        usleep(400_000)
        cancel.cancel()
        wait(for: [done], timeout: 6)
        guard case .stopped = outcome else {
            return XCTFail("멈춤으로 끝나야 한다: \(String(describing: outcome))")
        }
    }

    /// **정상으로 끝난 정상 JSON은 로그인 문구가 섞여 있어도 그대로 읽는다.**
    ///
    /// 고치기 전에는 파싱 전에 무조건 로그인 문구를 봐서, 본문에 그런 글자가 든
    /// 멀쩡한 응답이 «로그인이 필요합니다»로 바뀌었다.
    func test정상JSON에로그인문구가있어도읽는다() throws {
        let exe = try script(
            "echo '{\"notice\":\"session expired earlier, signed in again\",\"weekly\": 42}'"
        )
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success(let readings):
            XCTAssertEqual(readings.first?.usedPercent, 42)
        case .stopped:
            XCTFail("멈춤으로 보면 안 된다")
        case .failure(let title, _, _, let kind):
            XCTFail("정상인데 실패로 봤다: \(title) / \(kind)")
        }
    }

    /// 파싱이 안 될 때는 로그인 문구를 본다(내장 넷과 같은 차례).
    func test파싱실패때는로그인문구를본다() throws {
        let exe = try script("echo 'please log in first'")
        switch ProbeRunner.run(probe(exe), timeout: 10) {
        case .success: XCTFail("성공으로 보면 안 된다")
        case .stopped: XCTFail("멈춤으로 보면 안 된다")
        case .failure(_, _, _, let kind): XCTAssertEqual(kind, .needsLogin)
        }
    }
}
