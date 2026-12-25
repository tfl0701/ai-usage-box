import XCTest
@testable import UsageBoxCore

/// 비율과 시각은 모두 지어낸 값이다.
private let 서울 = TimeZone(identifier: "Asia/Seoul")!

private func seoul(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = 서울
    var c = DateComponents()
    c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
    return cal.date(from: c)!
}

final class UsageMathTests: XCTestCase {
    func testDisplayPercent() {
        XCTAssertEqual(UsageMath.displayPercent(0), 0)
        XCTAssertEqual(UsageMath.displayPercent(100), 100)
        XCTAssertEqual(UsageMath.displayPercent(23.61784095526874), 24)
        XCTAssertEqual(UsageMath.displayPercent(41.07526683941258), 41)
        XCTAssertEqual(UsageMath.displayPercent(61.50837219460853), 62)
        // 0보다 크면 0으로 내려가지 않는다.
        XCTAssertEqual(UsageMath.displayPercent(0.2), 1)
        // 100보다 작으면 100으로 올라가지 않는다.
        XCTAssertEqual(UsageMath.displayPercent(99.6), 99)
    }

    func testFillWidth() {
        XCTAssertEqual(UsageMath.fillWidth(displayPercent: 0, trackWidth: 119), 0)
        XCTAssertEqual(UsageMath.fillWidth(displayPercent: 1, trackWidth: 119), 2)   // 양수는 최소 2
        XCTAssertEqual(UsageMath.fillWidth(displayPercent: 100, trackWidth: 119), 119)
    }

    func testSeverity() {
        XCTAssertEqual(UsageSeverity.of(displayPercent: 79), .normal)
        XCTAssertEqual(UsageSeverity.of(displayPercent: 80), .warn)
        XCTAssertEqual(UsageSeverity.of(displayPercent: 94), .warn)
        XCTAssertEqual(UsageSeverity.of(displayPercent: 95), .limit)
        XCTAssertEqual(UsageSeverity.of(displayPercent: 100), .limit)
    }
}

final class UsageTextTests: XCTestCase {
    func testResetTimeIs24HourZeroPadded() {
        XCTAssertEqual(UsageText.resetTime(seoul(2026, 3, 5, 8, 7), timeZone: 서울), "03/05 08:07")
        XCTAssertEqual(UsageText.resetTime(seoul(2026, 11, 18, 21, 40), timeZone: 서울), "11/18 21:40")
        XCTAssertEqual(UsageText.resetTime(nil), "시각 미확인")
    }

    func testNote() {
        let t = seoul(2026, 3, 14, 19, 20)
        XCTAssertEqual(UsageText.note(issue: .queryFailed, lastSuccessAt: t, hasValue: true, timeZone: 서울),
                       "조회 실패 · 마지막 조회 03/14 19:20")
        XCTAssertEqual(UsageText.note(issue: .needsLogin, lastSuccessAt: nil, hasValue: false),
                       "로그인 필요 · 기록 없음")
        XCTAssertEqual(UsageText.note(issue: .staleValue, lastSuccessAt: t, hasValue: true, timeZone: 서울),
                       "오래된 값 · 마지막 조회 03/14 19:20")
    }

    func testValueTextHidesBangWhenMuted() {
        XCTAssertEqual(UsageText.valueText(displayPercent: 86, muted: false), "! 86")
        XCTAssertEqual(UsageText.valueText(displayPercent: 86, muted: true), "86")
        XCTAssertEqual(UsageText.valueText(displayPercent: 62, muted: false), "62")
    }
}

final class StateMapperTests: XCTestCase {
    let policy = StatePolicy.default
    let now = seoul(2026, 3, 14, 19, 40)

    private func state(readings: [LimitReading], success: Date?, failure: FailureKind?) -> ProviderState {
        ProviderState(readings: readings, lastSuccessAt: success, lastFailure: failure)
    }

    func testFreshSuccessHasNoIssue() {
        let s = state(readings: [LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil)],
                      success: now.addingTimeInterval(-60), failure: nil)
        let row = StateMapper.row(item: UsageItem(.claude), state: s, now: now, policy: policy)
        XCTAssertNil(row.issue)
        XCTAssertFalse(row.isLoading)
    }

    func testStaleAfterFifteenMinutes() {
        let s = state(readings: [LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil)],
                      success: now.addingTimeInterval(-16 * 60), failure: nil)
        let row = StateMapper.row(item: UsageItem(.claude), state: s, now: now, policy: policy)
        XCTAssertEqual(row.issue, .staleValue)
        XCTAssertEqual(row.weekly?.usedPercent, 36)   // 마지막 값은 그대로
    }

    /// 로그인 필요 → 조회 실패 → 오래된 값 순으로 센다.
    func testIssuePriority() {
        let readings = [LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil)]
        let old = now.addingTimeInterval(-60 * 60)
        XCTAssertEqual(
            StateMapper.row(item: UsageItem(.claude), state: state(readings: readings, success: old, failure: .needsLogin), now: now, policy: policy).issue,
            .needsLogin
        )
        XCTAssertEqual(
            StateMapper.row(item: UsageItem(.claude), state: state(readings: readings, success: old, failure: .timedOut), now: now, policy: policy).issue,
            .queryFailed
        )
        XCTAssertEqual(
            StateMapper.row(item: UsageItem(.claude), state: state(readings: readings, success: old, failure: nil), now: now, policy: policy).issue,
            .staleValue
        )
    }

    /// 실패해도 값이 0%가 되지 않는다.
    func testFailureKeepsLastValue() {
        let s = state(readings: [LimitReading(window: .weekly, usedPercent: 52, resetsAt: nil)],
                      success: now.addingTimeInterval(-120), failure: .exitFailure)
        let row = StateMapper.row(item: UsageItem(.codex), state: s, now: now, policy: policy)
        XCTAssertEqual(row.issue, .queryFailed)
        XCTAssertEqual(row.weekly?.usedPercent, 52)
        XCTAssertFalse(row.hasNoValue)
    }

    func testNeverSucceededShowsLoadingThenNoRecord() {
        let loading = StateMapper.row(item: UsageItem(.grok), state: ProviderState(), now: now, policy: policy)
        XCTAssertTrue(loading.isLoading)
        XCTAssertTrue(loading.hasNoValue)
        XCTAssertNil(loading.issue)

        let failed = StateMapper.row(item: UsageItem(.grok),
                                     state: state(readings: [], success: nil, failure: .notInstalled),
                                     now: now, policy: policy)
        XCTAssertFalse(failed.isLoading)
        XCTAssertTrue(failed.hasNoValue)
        XCTAssertEqual(failed.issue, .queryFailed)
    }

    func testModelKeepsDisplayOrder() {
        let m = StateMapper.model(items: BuiltinItems.all.filter { BuiltinItems.defaultEnabledIDs.contains($0.id) }, state: UsageState(), now: now, policy: policy)
        XCTAssertEqual(m.rows.map(\.id), ["gemini", "claude", "codex", "grok"])
    }
}

final class UsageStoreTests: XCTestCase {
    func testRoundTrip() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = UsageStore(url: url)
        var s = UsageState()
        s["gemini"] = ProviderState(
            readings: [LimitReading(window: .weekly, usedPercent: 23.6, resetsAt: seoul(2026, 3, 20, 14, 42))],
            lastSuccessAt: seoul(2026, 3, 14, 19, 20),
            lastFailure: nil
        )
        store.save(s)

        let back = store.load()
        XCTAssertEqual(back["gemini"].readings.first?.usedPercent ?? 0, 23.6, accuracy: 0.0001)
        XCTAssertEqual(back["gemini"].lastSuccessAt, seoul(2026, 3, 14, 19, 20))
        XCTAssertEqual(back["claude"], ProviderState())
    }

    func testMissingFileGivesEmptyState() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-missing-\(UUID().uuidString).json")
        XCTAssertEqual(UsageStore(url: url).load(), UsageState())
    }
}

/// 항목마다 따로 실패하고, 마지막 성공 값이 남는지.
final class UsageEngineTests: XCTestCase {
    /// 정해진 결과 하나를 내는 시험용 일거리.
    private struct StubOne: UsageJob, @unchecked Sendable {
        let id: String
        let result: CollectResult
        var itemIDs: [String] { [id] }
        func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] { [id: result] }
        func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
            [id: result]
        }
    }

    private let 넷 = ItemConfig(enabledIDs: Set(BuiltinItems.defaultEnabledIDs))

    func testPartialFailureKeepsOtherProviders() async {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-engine-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = UsageStore(url: url)

        let good: [any UsageJob] = [
            StubOne(id: "gemini", result: .ok([LimitReading(window: .weekly, usedPercent: 23.6, resetsAt: nil)])),
            StubOne(id: "claude", result: .ok([LimitReading(window: .weekly, usedPercent: 36, resetsAt: nil)])),
            StubOne(id: "codex", result: .ok([LimitReading(window: .weekly, usedPercent: 52, resetsAt: nil)])),
            StubOne(id: "grok", result: .ok([LimitReading(window: .weekly, usedPercent: 62, resetsAt: nil)])),
        ]
        let engine = UsageEngine(config: 넷, store: store, makeJobs: { _ in good })
        let first = await engine.refresh()
        XCTAssertEqual(first.rows.compactMap { $0.weekly?.usedPercent }.count, 4)
        XCTAssertTrue(first.rows.allSatisfy { $0.issue == nil })

        // 이제 Codex만 실패시킨다. 나머지는 그대로, Codex는 마지막 값 + 조회 실패.
        var next = good
        next[2] = StubOne(id: "codex", result: .fail(.timedOut))
        let engine2 = UsageEngine(config: 넷, store: store, makeJobs: { _ in next })
        let second = await engine2.refresh()
        let codex = second.rows.first { $0.id == "codex" }!
        XCTAssertEqual(codex.issue, .queryFailed)
        XCTAssertEqual(codex.weekly?.usedPercent, 52)
        XCTAssertNil(second.rows.first { $0.id == "grok" }!.issue)
    }

    func testLoginFailureBecomesNeedsLogin() async {
        let engine = UsageEngine(
            config: ItemConfig(enabledIDs: ["claude"]), store: nil,
            makeJobs: { _ in [StubOne(id: "claude", result: .fail(.needsLogin))] }
        )
        let m = await engine.refresh()
        XCTAssertEqual(m.rows.first { $0.id == "claude" }!.issue, .needsLogin)
    }

    /// 켠 것이 없으면 명령을 아예 돌리지 않는다.
    func test모두끄면조회하지않는다() async {
        nonisolated(unsafe) var 불렸나 = false
        let engine = UsageEngine(config: ItemConfig(enabledIDs: []), store: nil, makeJobs: { _ in
            불렸나 = true
            return []
        })
        let m = await engine.refresh()
        XCTAssertTrue(m.isEmpty)
        XCTAssertFalse(불렸나, "일거리를 짜지도 않아야 한다")
    }
}

/// 시간 초과 때 자식 프로세스까지 정리하는지.
final class ChildProcessTests: XCTestCase {
    func testLongOutputDoesNotBlockPipe() throws {
        // 64KB 파이프 버퍼보다 큰 출력을 내도 막히지 않는다.
        // 끝없이 쏟아내면 이제 **4MB 상한에서 끊고** 실패로 친다. 시간 초과가 아니라
        // 상한으로 끝나야 하므로 기한은 넉넉히 준다.
        let outcome = try CommandRunner.run(
            executable: "/usr/bin/yes",
            arguments: ["usage-box-pipe-test"],
            environment: ["PATH": "/usr/bin:/bin"],
            timeout: 20
        )
        XCTAssertTrue(outcome.overflowed, "상한에서 끊어야 한다")
        XCTAssertFalse(outcome.timedOut, "시간 초과로 끝난 게 아니다")
        XCTAssertGreaterThan(outcome.stdout.count, 200_000, "파이프가 막히지 않고 계속 읽혔다")
        XCTAssertLessThanOrEqual(outcome.stdout.count, ChildProcess.maxStdoutBytes)
    }

    func testTimeoutKillsProcessGroupIncludingGrandchild() throws {
        let marker = "usage-box-grandchild-\(UUID().uuidString)"
        let script = "/bin/sleep 60 & sleep 60"
        let child = try ChildProcess(
            executable: "/bin/sh",
            arguments: ["-c", "\(script) # \(marker)"],
            environment: ["PATH": "/usr/bin:/bin"],
            pipeStdin: false
        )
        // 손주가 뜰 틈을 준다.
        Thread.sleep(forTimeInterval: 0.4)
        let group = child.pid
        child.terminateGroup()
        Thread.sleep(forTimeInterval: 0.3)
        // 프로세스 그룹이 남아 있지 않아야 한다.
        XCTAssertEqual(killpg(group, 0), -1, "프로세스 그룹이 아직 살아 있다")
    }

    func testExitCodeAndOutput() throws {
        let outcome = try CommandRunner.run(
            executable: "/bin/echo",
            arguments: ["안녕"],
            environment: ["PATH": "/usr/bin:/bin"],
            timeout: 5
        )
        XCTAssertFalse(outcome.timedOut)
        XCTAssertEqual(outcome.exitCode, 0)
        XCTAssertEqual(String(decoding: outcome.stdout, as: UTF8.self), "안녕\n")
    }
}
