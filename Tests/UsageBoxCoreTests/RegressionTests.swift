import Darwin
import XCTest
@testable import UsageBoxCore

/// 한 번 잘못됐던 판정이 되살아나지 않는지: 로그인 문구, 참거짓, 오래된 값, 주간 값 없음,
/// 자식 그룹 정리, stderr 상한.
final class RegressionTests: XCTestCase {

    private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }

    private func claudeJSON(_ result: String, isError: Bool = false) -> Data {
        let obj: [String: Any] = ["result": result, "is_error": isError]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    // MARK: - "401" 부분 문자열 오판

    /// 정상 응답에 «9401 requests» 같은 숫자가 섞여도 로그인 필요로 보면 안 된다.
    func test정상응답속9401을로그인필요로보지않는다() throws {
        let text = """
        Current week (all models): 36% used · day 2 of 7 · resets Mar 19 at 4pm (Asia/Seoul)
        Last 24h · 9401 requests
        """
        let readings = try ClaudeUsageParser.parse(cliJSON: claudeJSON(text), now: utc(2026, 3, 14, 10, 0))
        XCTAssertEqual(readings.first?.window, .weekly)
        XCTAssertEqual(readings.first?.usedPercent, 36)
    }

    /// 사용량 줄이 멀쩡하면 로그인 문구가 섞여 있어도 값을 먼저 읽는다.
    func test사용량줄이있으면로그인문구보다값이먼저다() throws {
        let text = """
        Current week (all models): 36% used · resets Mar 19 at 4pm (Asia/Seoul)
        Tip: run /login to switch accounts
        """
        let readings = try ClaudeUsageParser.parse(cliJSON: claudeJSON(text), now: utc(2026, 3, 14, 10, 0))
        XCTAssertEqual(readings.first?.usedPercent, 36)
    }

    /// 주간 줄이 아예 없을 때만 로그인 문구를 본다.
    func test주간줄이없을때는로그인문구를본다() {
        let text = "You are not logged in. Please run /login to continue."
        XCTAssertThrowsError(try ClaudeUsageParser.parse(cliJSON: claudeJSON(text), now: Date())) { e in
            XCTAssertEqual(e as? UsageParseError, .needsLogin)
        }
    }

    /// 숫자 401은 HTTP 상태임이 분명한 꼴만 인정한다.
    func testHTTP상태로보이는401만인정한다() {
        for yes in ["401 Unauthorized", "HTTP 401", "http/1.1 401", "status: 401",
                    "status code 401", "code=401", "error: 401", "(401)", "[401]"] {
            XCTAssertTrue(ParseSupport.mentionsHTTP401(yes), "인정해야 함: \(yes)")
        }
        for no in ["9401 requests", "4010 tokens", "총 401건 처리", "v4.0.1",
                   "Last 24h · 9401 requests", "401k"] {
            XCTAssertFalse(ParseSupport.mentionsHTTP401(no), "인정하면 안 됨: \(no)")
        }
    }

    // MARK: - JSON true/false를 숫자로 받지 않는다

    func testJSON불리언을숫자로받지않는다() throws {
        let obj = try ParseSupport.json(#"{"t":true,"f":false,"n":1,"d":2.5,"s":"3"}"#.data(using: .utf8)!)
        XCTAssertNil(ParseSupport.double(obj["t"]), "true가 1.0이 되면 안 된다")
        XCTAssertNil(ParseSupport.double(obj["f"]), "false가 0.0이 되면 안 된다")
        XCTAssertEqual(ParseSupport.double(obj["n"]), 1)
        XCTAssertEqual(ParseSupport.double(obj["d"]), 2.5)
        XCTAssertEqual(ParseSupport.double(obj["s"]), 3)
        XCTAssertNil(ParseSupport.double(true))
        XCTAssertNil(ParseSupport.double(false))
    }

    // MARK: - 15분 «경과»는 딱 15분도 포함

    func test딱15분지나면오래된값이다() {
        let policy = StatePolicy.default
        let now = utc(2026, 3, 14, 10, 40)
        let state = ProviderState(
            readings: [LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil)],
            lastSuccessAt: now.addingTimeInterval(-policy.staleAfter)   // 딱 15분 전
        )
        let row = StateMapper.row(item: UsageItem(.claude), state: state, now: now, policy: policy)
        XCTAssertEqual(row.issue, .staleValue, "딱 15분도 «경과»로 봐야 한다")

        let 조금덜 = ProviderState(
            readings: state.readings,
            lastSuccessAt: now.addingTimeInterval(-policy.staleAfter + 1)
        )
        XCTAssertNil(StateMapper.row(item: UsageItem(.claude), state: 조금덜, now: now, policy: policy).issue)
    }

    // MARK: - 주간 값이 없는 응답은 성공이 아니다

    func test주간값없는응답은이전값을유지하고실패로둔다() async {
        let 성공 = CollectResult.ok([
            LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil),
            LimitReading(window: .fiveHour, usedPercent: 14, resetsAt: nil),
        ])
        let 주간없음 = CollectResult.ok([LimitReading(window: .fiveHour, usedPercent: 50, resetsAt: nil)])
        let stub = StubJob(id: "claude", results: [성공, 주간없음])
        let engine = UsageEngine(
            config: ItemConfig(enabledIDs: ["claude"]), store: nil, makeJobs: { _ in [stub] }
        )

        _ = await engine.refresh()
        let 첫판 = await engine.currentModel().rows.first { $0.id == "claude" }
        XCTAssertEqual(첫판?.weekly?.usedPercent, 36)
        XCTAssertNil(첫판?.issue)

        _ = await engine.refresh()
        let 둘째판 = await engine.currentModel().rows.first { $0.id == "claude" }
        XCTAssertEqual(둘째판?.weekly?.usedPercent, 36, "이전 주간 값을 그대로 둬야 한다")
        XCTAssertEqual(둘째판?.fiveHour?.usedPercent, 14, "5시간 값도 덮이면 안 된다")
        XCTAssertEqual(둘째판?.issue, .queryFailed, "조회 실패로 둬야 한다")
    }

    // MARK: - 파싱 실패 때 stderr의 로그인 문구를 본다

    func test파싱실패때stderr로그인문구를본다() {
        let 로그인 = Data("Error: you are not logged in. Please run /login\n".utf8)
        XCTAssertEqual(failureKind(for: UsageParseError.badFormat("JSON"), stderr: 로그인), .needsLogin)
        XCTAssertEqual(failureKind(for: UsageParseError.missingField("x"), stderr: 로그인), .needsLogin)

        let 그냥오류 = Data("Error: unexpected token\n".utf8)
        XCTAssertEqual(failureKind(for: UsageParseError.badFormat("JSON"), stderr: 그냥오류), .badOutput)
        XCTAssertEqual(failureKind(for: UsageParseError.needsLogin, stderr: Data()), .needsLogin)
    }

    // MARK: - terminateGroup은 우두머리가 먼저 끝나도 그룹을 비운다

    /// 자식(우두머리)은 바로 끝나고 손주만 남는 경우에도 그룹 전체를 끝내야 한다.
    func test우두머리가먼저끝나도그룹에남은것을끝낸다() throws {
        let env = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        let child = try ChildProcess(
            executable: "/bin/sh",
            arguments: ["-c", "sleep 60 & echo $!; exit 0"],
            environment: env,
            pipeStdin: false
        )
        // 손주 번호를 받고 우두머리가 끝나기를 기다린다.
        guard let line = child.out.readLine(deadline: Date().addingTimeInterval(5)),
              let 손주 = pid_t(line.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return XCTFail("손주 번호를 못 읽음") }
        XCTAssertEqual(child.wait(deadline: Date().addingTimeInterval(5)), 0, "우두머리가 먼저 끝나야 하는 시험")
        XCTAssertEqual(kill(손주, 0), 0, "아직은 살아 있어야 한다")

        let 시작 = Date()
        child.terminateGroup()
        XCTAssertLessThan(Date().timeIntervalSince(시작), 6.0, "무기한으로 기다리면 안 된다")

        // 그룹 SIGKILL이 건너뛰어지지 않았다면 손주도 끝났다.
        var 죽음 = false
        let 기한 = Date().addingTimeInterval(3)
        while Date() < 기한 {
            if kill(손주, 0) != 0 { 죽음 = true; break }
            usleep(50_000)
        }
        if !죽음 { kill(손주, SIGKILL) }
        XCTAssertTrue(죽음, "우두머리가 먼저 끝났다고 그룹 정리를 건너뛰면 안 된다")
    }

    // MARK: - stderr 상한

    func teststderr가한없이쌓이지않는다() throws {
        let env = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        // 1 MiB 넘게 stderr로 쏟아낸다.
        let r = try CommandRunner.run(
            executable: "/bin/sh",
            arguments: ["-c", "for i in $(seq 1 2000); do head -c 1024 /dev/zero | tr '\\0' 'x' >&2; echo >&2; done"],
            environment: env,
            timeout: 30
        )
        XCTAssertFalse(r.timedOut)
        XCTAssertLessThanOrEqual(r.stderr.count, 64 * 1024, "stderr 상한 64 KiB를 넘었다")
        XCTAssertGreaterThan(r.stderr.count, 1024, "앞부분은 남아 있어야 한다")
    }
}

/// 정해진 결과를 차례로 내는 시험용 일거리.
final class StubJob: UsageJob, @unchecked Sendable {
    let id: String
    private let lock = NSLock()
    private var queue: [CollectResult]

    init(id: String, results: [CollectResult]) {
        self.id = id
        self.queue = results
    }

    var itemIDs: [String] { [id] }

    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
        lock.lock(); defer { lock.unlock() }
        return [id: queue.isEmpty ? .fail(.badOutput) : queue.removeFirst()]
    }

    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
        run(now: now, timeout: timeout)
    }
}
