import XCTest
@testable import UsageBoxCore

/// 가짜 일거리. 신호를 받을 때까지 멈춰 있어 «조회 중»을 흉내 낸다.
private final class FakeJob: UsageJob, @unchecked Sendable {
    let itemIDs: [String]
    let percent: Double
    /// 이 신호가 열릴 때까지 기다린다. nil이면 바로 돌려준다.
    let gate: DispatchSemaphore?
    /// 몇 번 돌았는지.
    let counter: Counter
    /// 취소되면 참. 작업 스레드가 쓰고 시험 쪽이 읽으므로 자물쇠로 지킨다.
    private let flagLock = NSLock()
    private var cancelSeen = false
    var sawCancel: Bool { flagLock.lock(); defer { flagLock.unlock() }; return cancelSeen }
    /// 참이면 취소됐을 때 «멈춤»을 돌려준다(진짜 수집기처럼).
    let stopWhenCancelled: Bool

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [[String]] = []
        /// 시험 쪽에서 읽는다. 쓰는 쪽과 겹치므로 자물쇠를 거친다.
        var rounds: [[String]] { lock.lock(); defer { lock.unlock() }; return kept }
        func add(_ ids: [String]) { lock.lock(); kept.append(ids); lock.unlock() }
    }

    init(
        itemIDs: [String], percent: Double, gate: DispatchSemaphore?, counter: Counter,
        stopWhenCancelled: Bool = false
    ) {
        self.itemIDs = itemIDs
        self.percent = percent
        self.gate = gate
        self.counter = counter
        self.stopWhenCancelled = stopWhenCancelled
    }

    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
        run(now: now, timeout: timeout, cancel: CommandCancel())
    }

    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
        counter.add(itemIDs)
        if let gate { _ = gate.wait(timeout: .now() + 5) }
        if cancel.isCancelled {
            flagLock.lock(); cancelSeen = true; flagLock.unlock()
            if stopWhenCancelled {
                return Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, CollectResult.stopped()) })
            }
        }
        let readings = [LimitReading(window: .weekly, usedPercent: percent, resetsAt: nil)]
        return Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, CollectResult.ok(readings)) })
    }
}

@MainActor
final class EngineOrderTests: XCTestCase {

    private func item(_ id: String) -> UsageItem {
        UsageItem(
            id: id, name: id, letter: String(id.prefix(1)),
            probe: CustomProbe(executable: "/bin/echo", arguments: [], weeklyPercentPath: "a")
        )
    }

    /// 조회 중에 요청이 오면 **그때마다 한 번씩 더** 돈다.
    ///
    /// 고치기 전에는 `if refreshAgain`이라 «한 번만 더»였다. 1회차 중에 켠 것은
    /// 2회차에 반영되지만, **2회차 중에 또 켜면** 그 AI는 다음 자동 갱신까지 안 나왔다.
    /// 그래서 2회차가 도는 동안 한 번 더 요청해 3회차가 도는지 본다.
    func test연달아요청하면그만큼더돈다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 10, gate: gate, counter: counter)]
        }

        func 회차가(_ n: Int) async throws {
            let 끝 = Date().addingTimeInterval(3)
            while counter.rounds.count < n, Date() < 끝 { try await Task.sleep(nanoseconds: 5_000_000) }
        }

        let first = Task { await engine.refresh() }
        try await 회차가(1)                 // 1회차가 신호 앞에서 멈춰 있다
        _ = await engine.refresh()          // «끝나면 한 번 더»
        gate.signal()                       // 1회차 풀어 주기 → 2회차 시작
        try await 회차가(2)
        _ = await engine.refresh()          // 2회차가 도는 중에 또 요청
        gate.signal()                       // 2회차 풀어 주기 → 3회차가 돌아야 한다
        try await 회차가(3)
        gate.signal(); gate.signal()
        _ = await first.value

        XCTAssertGreaterThanOrEqual(counter.rounds.count, 3,
            "2회차 중에 온 요청까지 받아 3회차가 돌아야 한다")
    }

    /// 하나를 끈다고 켜 둔 나머지의 정상 결과까지 버리지 않는다.
    /// 고치기 전에는 `apply`가 회차 번호를 올려 **그 회차 전부**를 버렸다.
    func test하나를꺼도나머지결과는남는다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a", "b"], custom: [item("a"), item("b")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 30, gate: gate, counter: counter)]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        // 도는 동안 b를 끈다.
        await engine.apply(config: ItemConfig(enabledIDs: ["a"], custom: [item("a"), item("b")]))
        gate.signal(); gate.signal()
        _ = await first.value

        let model = await engine.currentModel()
        XCTAssertEqual(model.rows.count, 1, "켠 항목만 남는다")
        XCTAssertEqual(model.rows.first?.item.id, "a")
        XCTAssertEqual(model.rows.first?.weekly?.usedPercent, 30,
            "a의 정상 결과는 b를 껐다고 버려지면 안 된다")
        XCTAssertNil(model.rows.first?.issue)
    }

    /// 고친 항목의 늦은 결과는 그 항목만 버린다.
    func test고친항목의늦은결과는그항목만버린다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a", "b"], custom: [item("a"), item("b")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 55, gate: gate, counter: counter)]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        // b의 명령을 바꾼다. 돌고 있던 b의 결과는 옛 명령의 것이라 쓰면 안 된다.
        var 고친b = item("b")
        고친b.probe = CustomProbe(executable: "/bin/ls", arguments: [], weeklyPercentPath: "z")
        await engine.apply(config: ItemConfig(enabledIDs: ["a", "b"], custom: [item("a"), 고친b]))
        gate.signal(); gate.signal()
        _ = await first.value

        let model = await engine.currentModel()
        let a = model.rows.first { $0.item.id == "a" }
        let b = model.rows.first { $0.item.id == "b" }
        XCTAssertEqual(a?.weekly?.usedPercent, 55, "손대지 않은 a는 그대로 쓴다")
        XCTAssertNil(b?.weekly, "고친 b의 옛 결과는 버린다")
        XCTAssertEqual(b?.isLoading, true, "b는 다시 조회를 기다린다")
    }

    /// 끈 AI의 조회는 손잡이를 당겨 끝낸다.
    func test끈항목의조회는취소된다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let jobs = JobBox()
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { items in
            let j = FakeJob(itemIDs: items.map(\.id), percent: 70, gate: gate, counter: counter)
            jobs.keep(j)
            return [j]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        await engine.apply(config: ItemConfig(enabledIDs: [], custom: [item("a")]))
        gate.signal()
        _ = await first.value

        XCTAssertEqual(jobs.all.first?.sawCancel, true, "끈 항목의 조회는 취소돼야 한다")
    }

    // MARK: - 늦게 온 설정과 화면 갱신

    /// **늦게 온 설정은 무시한다.** 차례 번호가 더 낮은 `apply`가 새 설정을 덮으면 안 된다.
    ///
    /// 고치기 전에는 번호가 없어, 두 Task가 뒤바뀐 차례로 들어오면 나중에 도착한
    /// 옛 설정이 이겼다.
    func test늦게온설정은무시한다() async throws {
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a"), item("b")])
        let engine = UsageEngine(config: config, store: nil) { _ in [] }

        // 메인에서 a→b 차례로 바뀌었다고 하자. 도착은 뒤바뀐다.
        await engine.apply(config: ItemConfig(enabledIDs: ["b"], custom: [item("a"), item("b")]), seq: 2)
        await engine.apply(config: ItemConfig(enabledIDs: ["a"], custom: [item("a"), item("b")]), seq: 1)

        let model = await engine.currentModel()
        XCTAssertEqual(model.rows.map(\.item.id), ["b"], "늦게 온 옛 설정이 이기면 안 된다")
    }

    /// 판 번호는 상태나 설정이 바뀔 때마다 오른다(화면이 옛 판을 가릴 근거).
    func test판번호는바뀔때마다오른다() async throws {
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { _ in [] }
        let first = await engine.currentModel().revision
        await engine.apply(config: ItemConfig(enabledIDs: [], custom: [item("a")]), seq: 1)
        let second = await engine.currentModel().revision
        XCTAssertGreaterThan(second, first, "설정을 바꾸면 판 번호가 올라야 한다")
    }

    /// **조회가 끝나면 누가 시작했든 화면이 갱신된다.**
    /// 엔진이 새 판을 밀어 주므로, 시작한 쪽이 결과를 버려도 화면은 최신이다.
    func test회차가끝나면새판을밀어준다() async throws {
        let counter = FakeJob.Counter()
        let sink = ModelSink()
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(
            config: config, store: nil,
            makeJobs: { items in
                [FakeJob(itemIDs: items.map(\.id), percent: 64, gate: nil, counter: counter)]
            },
            publish: { model in sink.put(model) }
        )

        _ = await engine.refresh()
        XCTAssertEqual(sink.last?.rows.first?.weekly?.usedPercent, 64,
            "회차가 끝나면 그 결과가 화면 쪽으로 가야 한다")
    }

    // MARK: - 멈춘 회차

    /// **껐다 바로 다시 켠 항목에 «우리가 멈춘 것»을 실패로 적지 않는다.**
    /// 상태를 그대로 두고 한 회차 더 돌려 다시 조회한다.
    func test껐다다시켠항목에실패를적지않는다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 80, gate: gate, counter: counter,
                     stopWhenCancelled: true)]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }

        // 껐다가(조회 취소) 바로 다시 켠다.
        await engine.apply(config: ItemConfig(enabledIDs: [], custom: [item("a")]), seq: 1)
        await engine.apply(config: ItemConfig(enabledIDs: ["a"], custom: [item("a")]), seq: 2)
        gate.signal()                       // 1회차: 멈춤으로 돌아온다
        let 끝 = Date().addingTimeInterval(3)
        while counter.rounds.count < 2, Date() < 끝 { try await Task.sleep(nanoseconds: 5_000_000) }
        gate.signal(); gate.signal()        // 2회차 풀어 주기
        _ = await first.value

        XCTAssertGreaterThanOrEqual(counter.rounds.count, 2, "멈춘 항목은 다시 조회해야 한다")
        let row = await engine.currentModel().rows.first
        XCTAssertNil(row?.issue, "우리가 멈춘 것을 실패로 적으면 안 된다")
        XCTAssertEqual(row?.weekly?.usedPercent, 80, "다시 조회한 값이 들어와야 한다")
    }

    // MARK: - 되돌이

    /// 도는 동안 요청이 여러 번 와도 **다음 한 회차**로 합쳐진다.
    func test여러번요청해도다음한회차로합쳐진다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 12, gate: gate, counter: counter)]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        // 1회차가 멈춰 있는 동안 세 번 더 요청한다.
        _ = await engine.refresh()
        _ = await engine.refresh()
        _ = await engine.refresh()
        gate.signal(); gate.signal()
        _ = await first.value

        XCTAssertEqual(counter.rounds.count, 2, "세 번 요청해도 회차는 둘(지금 것 + 다음 한 회)")
    }

    /// **작업이 취소되면 더 돌지 않는다.**
    /// 고치기 전에는 `while refreshAgain`에 탈출이 없어 취소한 뒤에도 한 회차 더 돌았다.
    func test작업이취소되면더돌지않는다() async throws {
        let counter = FakeJob.Counter()
        let gate = DispatchSemaphore(value: 0)
        let config = ItemConfig(enabledIDs: ["a"], custom: [item("a")])
        let engine = UsageEngine(config: config, store: nil) { items in
            [FakeJob(itemIDs: items.map(\.id), percent: 33, gate: gate, counter: counter)]
        }

        let first = Task { await engine.refresh() }
        while counter.rounds.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        _ = await engine.refresh()          // «끝나면 한 번 더»
        first.cancel()                      // 그 사이 작업이 취소됐다
        gate.signal(); gate.signal()
        _ = await first.value
        // 더 돌 틈을 준다.
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(counter.rounds.count, 1, "취소된 뒤에는 더 돌지 않아야 한다")
    }
}

/// 엔진이 밀어 준 판을 받아 두는 시험용 그릇.
private final class ModelSink: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [BoxModel] = []
    func put(_ m: BoxModel) { lock.lock(); kept.append(m); lock.unlock() }
    var last: BoxModel? { lock.lock(); defer { lock.unlock() }; return kept.last }
}

/// 가짜 일거리를 시험에서 들여다보려고 담아 둔다.
private final class JobBox: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [FakeJob] = []
    func keep(_ j: FakeJob) { lock.lock(); kept.append(j); lock.unlock() }
    var all: [FakeJob] { lock.lock(); defer { lock.unlock() }; return kept }
}