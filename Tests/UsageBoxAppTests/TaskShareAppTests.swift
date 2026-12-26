import AppKit
import SwiftUI
import TestSupport
import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// 훑는 객체의 대역. 부른 것을 세고, 시험이 놓아줄 때까지 기다릴 수 있다.
private final class SpyScanner: TaskShareScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Set<Provider>] = []
    let gate: DispatchSemaphore
    let started: DispatchSemaphore
    let waits: Bool
    var name: String
    /// 이번에 알 수 없다고 할 AI.
    var unknown: Set<Provider> = []
    private let onEnd: ((_ canceled: Bool) -> Void)?
    private(set) var sawCancel = false

    init(name: String = "지어낸 작업", waits: Bool = false, gate: DispatchSemaphore = .init(value: 0),
         started: DispatchSemaphore = .init(value: 0), onEnd: ((Bool) -> Void)? = nil) {
        self.name = name
        self.waits = waits
        self.gate = gate
        self.started = started
        self.onEnd = onEnd
    }

    var asked: [Set<Provider>] { lock.lock(); defer { lock.unlock() }; return calls }

    func scan(_ providers: Set<Provider>, now: Date, isCancelled: () -> Bool) -> [Provider: TaskShareState]? {
        lock.lock(); calls.append(providers); lock.unlock()
        started.signal()
        if waits { gate.wait() }
        sawCancel = isCancelled()
        onEnd?(sawCancel)
        // 멈추라는 말을 듣지 못하고 끝까지 간 셈 친다. 받는 쪽이 버려야 한다.
        return Dictionary(uniqueKeysWithValues: providers.subtracting(unknown).map {
            ($0, .ready([TaskShareRow(name: name, percent: 100)]))
        })
    }
}

@MainActor
private func pump(until done: () -> Bool) {
    let end = Date().addingTimeInterval(5)
    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

@MainActor
final class TaskShareCenterTests: XCTestCase {

    private let four = [Provider.gemini, .claude, .codex, .grok].map { UsageItem($0) }
    /// 직접 추가한 AI. 작업별 자료가 없다.
    private let own = UsageItem(id: "own", name: "나래", letter: "나")
    private let done = TaskShareState.ready([TaskShareRow(name: "지어낸 작업", percent: 100)])

    /// 결과에서 빠진 AI는 앞의 값을 둔다.
    func test이번에알수없는AI는앞의값을둔다() {
        let spy = SpyScanner()
        let center = TaskShareCenter(makeScanner: { spy })
        center.apply(isOn: true, items: four)
        pump { center.shares?["claude"] == done }
        spy.unknown = [.gemini]
        spy.name = "다음 작업"
        center.refresh()
        let next = TaskShareState.ready([TaskShareRow(name: "다음 작업", percent: 100)])
        pump { center.shares?["claude"] == next }
        XCTAssertEqual(center.shares, ["gemini": done, "claude": next, "codex": next, "grok": next])
    }

    private func every(_ state: TaskShareState) -> [String: TaskShareState] {
        Dictionary(uniqueKeysWithValues: four.map { ($0.id, state) })
    }

    /// 꺼져 있으면 훑는 객체를 만들지도 않는다. 그래서 기록 파일을 열 길이 없다.
    func test꺼져있으면읽지않는다() {
        var made = 0
        let center = TaskShareCenter { made += 1; return SpyScanner() }
        center.apply(isOn: false, items: four)
        center.refresh()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(made, 0)
        XCTAssertNil(center.shares)
    }

    func test켜면계산중을거쳐비중이나온다() {
        let spy = SpyScanner()
        let center = TaskShareCenter { spy }
        var seen: [[String: TaskShareState]?] = []
        center.onChange = { seen.append($0) }
        center.apply(isOn: true, items: four)
        XCTAssertEqual(center.shares, every(.calculating))
        pump { seen.count == 2 }
        XCTAssertEqual(center.shares, every(done))
        XCTAssertEqual(spy.asked, [Set(Provider.defaultEnabled)])
    }

    /// 박스에서 끈 AI의 기록은 읽지 않는다.
    func test보이는AI의기록만읽는다() {
        let spy = SpyScanner()
        let center = TaskShareCenter { spy }
        center.apply(isOn: true, items: [UsageItem(.codex), own])
        pump { center.shares?["codex"] == self.done }
        XCTAssertEqual(spy.asked, [[.codex]])
        center.apply(isOn: true, items: [own])
        center.refresh()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(spy.asked.count, 1)
        XCTAssertEqual(center.shares, [:])
    }

    /// 도는 중에 끄면 멈추라고 알리고, 늦게 온 결과는 버린다.
    func test끈뒤에온결과는버린다() {
        let spy = SpyScanner(waits: true)
        let center = TaskShareCenter { spy }
        center.apply(isOn: true, items: four)
        spy.started.wait()
        center.apply(isOn: false, items: four)
        spy.gate.signal()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(spy.sawCancel)
        XCTAssertNil(center.shares)
    }

    /// 켠 채 박스에서 작업별 자료가 있는 AI를 모두 끄면, 끈 것과 같이 멈추고 읽어 둔 것을 버린다.
    /// 다시 켜면 새로 읽고, 그 사이 끝난 옛 계산은 끼어들지 않는다.
    func test읽을AI를모두빼면멈추고버린다() {
        weak var first: SpyScanner?
        var made = 0
        let gate = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        let canceled = expectation(description: "멈춤을 들었다")
        let center = TaskShareCenter {
            made += 1
            guard made == 1 else { return SpyScanner(name: "새 작업") }
            let spy = SpyScanner(name: "옛 작업", waits: true, gate: gate, started: started) { if $0 { canceled.fulfill() } }
            first = spy
            return spy
        }
        center.apply(isOn: true, items: four)
        started.wait()
        center.apply(isOn: true, items: [own])
        XCTAssertEqual(center.shares, [:])
        center.apply(isOn: true, items: four)
        XCTAssertEqual(center.shares, every(.calculating))
        var seen: [[String: TaskShareState]?] = []
        center.onChange = { seen.append($0) }
        gate.signal()
        wait(for: [canceled], timeout: 5)
        pump { center.shares?["claude"] != .calculating }
        let new = TaskShareState.ready([TaskShareRow(name: "새 작업", percent: 100)])
        XCTAssertEqual(seen, [every(new)], "옛 결과가 한 번도 보이지 않는다")
        XCTAssertEqual(made, 2)
        pump { first == nil }
        XCTAssertNil(first, "옛 제목을 든 객체가 남지 않는다")
    }

    /// 하나만 꺼도 돌던 계산을 멈추고, 남은 AI만으로 곧바로 다시 돈다.
    func test하나만빼도돌던계산을멈추고남은것만읽는다() {
        let canceled = expectation(description: "멈춤을 들었다")
        canceled.assertForOverFulfill = false   // 뒤에서 목록을 또 바꿀 때도 멈춘다
        let spy = SpyScanner(waits: true) { if $0 { canceled.fulfill() } }
        let center = TaskShareCenter { spy }
        center.apply(isOn: true, items: four)
        spy.started.wait()
        center.apply(isOn: true, items: [UsageItem(.codex)])
        spy.gate.signal()
        wait(for: [canceled], timeout: 5)
        spy.started.wait()
        XCTAssertEqual(spy.asked, [Set(Provider.defaultEnabled), [.codex]])
        XCTAssertEqual(center.shares, ["codex": .calculating], "멈춘 계산의 결과는 쓰지 않는다")
        // 다시 켠 AI는 옛 값이 아니라 계산 중부터 시작한다.
        center.apply(isOn: true, items: four)
        XCTAssertEqual(center.shares, every(.calculating))
        spy.gate.signal()
        spy.gate.signal()
        pump { center.shares?["claude"] == self.done }
        XCTAssertEqual(spy.asked.last, Set(Provider.defaultEnabled))
    }

    /// 도는 중의 새로고침은 겹쳐 돌지 않고 끝난 뒤 한 번만 더 돈다.
    func test겹쳐돌지않는다() {
        let spy = SpyScanner(waits: true)
        let center = TaskShareCenter { spy }
        center.apply(isOn: true, items: four)
        spy.started.wait()
        center.refresh()
        center.refresh()
        XCTAssertEqual(spy.asked.count, 1)
        spy.gate.signal()
        spy.gate.signal()
        pump { spy.asked.count == 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(spy.asked.count, 2)
    }
}

@MainActor
final class TaskShareSettingTests: XCTestCase {

    func test처음에는꺼져있고처음켤때만묻는다() {
        let d = MemoryDefaults()
        var asked = 0
        XCTAssertFalse(Settings.taskShare(d))
        XCTAssertFalse(Settings.toggleTaskShare(d) { asked += 1; return false })
        XCTAssertFalse(Settings.taskShare(d), "취소하면 켜지지 않는다")
        XCTAssertTrue(Settings.toggleTaskShare(d) { asked += 1; return true })
        XCTAssertTrue(Settings.taskShare(d))
        XCTAssertEqual(asked, 2, "취소했으면 다음에 다시 묻는다")
        XCTAssertFalse(Settings.toggleTaskShare(d) { asked += 1; return true })
        XCTAssertTrue(Settings.toggleTaskShare(d) { asked += 1; return true })
        XCTAssertEqual(asked, 2, "한 번 알렸으면 묻지 않는다")
    }

    /// 실제 사용량 그림에는 작업 제목이 들어갈 자리가 없다.
    func test실제사용량그림에는작업이없다() {
        let scene = SnapshotCommand.liveScene(model: BoxModel(rows: Array(TaskShareScenes.rows().prefix(4))))
        XCTAssertTrue(scene.showsDetail)
        XCTAssertNil(scene.taskPanel)
    }

    func test표본장면이모두있다() {
        for name in TaskShareScenes.names { XCTAssertNotNil(TaskShareScenes.scene(name)?.taskPanel, name) }
    }
}

/// 화면에 올리지 않은 창에서 상세의 내용과 자리를 본다.
@MainActor
final class TaskShareWindowTests: XCTestCase {

    private let model = BoxModel(rows: Array(TaskShareScenes.rows().prefix(4)))
    private let share = TaskShareState.ready([
        TaskShareRow(name: "여행 앱 로그인 고치기", percent: 70), TaskShareRow(name: "블로그 글 초안", percent: 30),
    ])

    private func controller(on: Bool = true) -> BoxWindowController {
        let c = BoxWindowController(model: model, defaults: MemoryDefaults(), presentOnScreen: false)
        if on { c.setTaskShares(["claude": share, "codex": .calculating]) }
        return c
    }

    private func move(_ c: BoxWindowController, toSlot index: Int) throws {
        let view = c.boxView
        let point = CGPoint(x: view.boxRect.minX + BoxGeometry.slotCenterX(index, perRow: 4), y: view.boxRect.midY)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        ))
        view.mouseMoved(with: event)
    }

    /// 머물러 상세를 연다. 그 순간 누가 진짜 마우스를 누르고 있으면 열지 않는 것이 맞으므로 다시 머문다.
    private func hover(_ c: BoxWindowController) {
        for _ in 0..<10 where c.detailWindow.alphaValue != 1 {
            c.boxView.onHoverChanged?(true)
            let end = Date().addingTimeInterval(HoverTiming.dwell + 0.3)
            pump { c.detailWindow.alphaValue == 1 || Date() > end }
        }
    }

    /// 끈 상태는 이전과 같다: 움직임을 받지 않고, 박스는 한 덩이 단추이고, 상세는 한도만 보인다.
    func test꺼져있으면이전과같다() throws {
        let c = controller()
        c.setTaskShares(nil)
        for c in [c, controller(on: false)] {
            try move(c, toSlot: 1)
            XCTAssertEqual(c.boxView.pointer, .zero)
            XCTAssertFalse(c.boxView.trackingAreas.contains { $0.options.contains(.mouseMoved) })
            XCTAssertEqual(c.boxView.accessibilityRole(), .button)
            XCTAssertTrue(c.boxView.slots.isEmpty)
            hover(c)
            XCTAssertNil(c.taskPanel)
            XCTAssertEqual(c.detailWindow.frame.height, BoxMetrics.panelSize(for: model).height)
        }
    }

    /// 머문 뒤 가리킨 칸으로 열리고, 옮기면 바로 바뀌고, 벗어나면 닫힌다.
    func test가리킨AI를펼치고옮기면바로바뀐다() throws {
        let c = controller()
        XCTAssertTrue(c.boxView.trackingAreas.contains { $0.options.contains(.mouseMoved) })
        try move(c, toSlot: 1)
        XCTAssertEqual(c.detailWindow.alphaValue, 0, "머물기 전에는 열리지 않는다")
        hover(c)
        XCTAssertEqual(c.taskPanel?.item.id, "claude")
        XCTAssertEqual(c.taskPanel?.state, share)
        try move(c, toSlot: 2)
        XCTAssertEqual(c.taskPanel?.item.id, "codex")
        XCTAssertEqual(c.taskPanel?.state, .calculating)
        try move(c, toSlot: 3)
        XCTAssertEqual(c.taskPanel?.state, .unavailable, "자료가 없는 AI")
        XCTAssertTrue(c.detailWindow.ignoresMouseEvents)
        XCTAssertFalse(c.detailWindow.canBecomeKey)
        c.boxView.onHoverChanged?(false)
        XCTAssertEqual(c.detailWindow.alphaValue, 0, "한 번에 닫는다")
    }

    /// 열린 채로 값이 오면 그 자리에서 바뀌고, 끄면 작업 정보가 남지 않는다.
    func test열린채로값이바뀌고끄면사라진다() {
        let c = controller()
        c.boxView.slots[2].setAccessibilityFocused(true)
        XCTAssertEqual(c.taskPanel?.state, .calculating)
        c.setTaskShares(["claude": share, "codex": share])
        XCTAssertEqual(c.taskPanel?.state, share)
        XCTAssertEqual(c.taskPanel?.item.id, "codex")
        c.setTaskShares(nil)
        XCTAssertNil(c.taskPanel)
        XCTAssertNil((c.detailView as? NSHostingView<DetailBoxView>)?.rootView.panel)
        XCTAssertEqual(c.detailWindow.frame.height, BoxMetrics.panelSize(for: model).height)
    }

    /// 떠 있는 상세를 바꿀 때 크기와 자리가 한 번에 바뀐다. 중간 모습이 있으면 그 순간 튄다.
    func test떠있는상세가한번에바뀐다() throws {
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        for above in [true, false] {
            let c = controller()
            let window = try XCTUnwrap(c.boxView.window)
            window.setFrameOrigin(CGPoint(x: area.midX, y: above ? area.minY : area.maxY - window.frame.height))
            c.boxView.pointer = CGPoint(x: BoxGeometry.slotCenterX(1, perRow: 4), y: 10)
            hover(c)
            try XCTSkipUnless(c.taskPanel?.tip?.isAtBottom == above, "이 화면에서는 볼 수 없다")

            func edge(_ frame: CGRect) -> CGFloat { above ? frame.minY : frame.maxY }
            let start = c.detailWindow.frame
            var seen: [CGRect] = []
            let tokens = [NSWindow.didResizeNotification, NSWindow.didMoveNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: c.detailWindow, queue: nil) { [weak c] _ in
                    MainActor.assumeIsolated { if let c { seen.append(c.detailWindow.frame) } }
                }
            }
            defer { tokens.forEach(NotificationCenter.default.removeObserver) }
            func check(_ change: () throws -> Void, line: UInt = #line) rethrows {
                seen = []
                try change()
                XCTAssertFalse(seen.isEmpty, "높이가 달라져야 볼 것이 있다", line: line)
                XCTAssertEqual(Set(seen.map(\.height)), [c.detailWindow.frame.height], "중간 크기", line: line)
                XCTAssertEqual(Set(seen.map(edge)), [edge(start)], "박스 쪽 변이 움직였다", line: line)
            }
            try check { try move(c, toSlot: 2) }
            check { c.setTaskShares(["claude": share, "codex": share]) }
            XCTAssertEqual(c.detailWindow.frame, start)
        }
    }

    /// 화면 읽기 초점이 오면 기다리지 않고 띄우고, 떠나거나 Esc면 닫는다. 끄면 칸도 설명도 없다.
    func test화면읽기초점() throws {
        let c = controller()
        XCTAssertEqual(c.boxView.accessibilityRole(), .group)
        let slots = try XCTUnwrap(c.boxView.accessibilityChildren() as? [BoxSlotElement])
        XCTAssertEqual(slots.map(\.itemID), ["gemini", "claude", "codex", "grok"])
        let spoken = try XCTUnwrap(slots[1].accessibilityValue() as? String)
        XCTAssertTrue(spoken.hasPrefix("클로드 사용량 중 작업별 비중. 최근 24시간 · 이 맥의 기록으로 추정. 여행 앱 로그인 고치기 70%"), spoken)
        XCTAssertTrue(spoken.contains("코덱스 5시간 한도 98% 사용"), spoken)

        slots[1].setAccessibilityFocused(true)
        XCTAssertEqual(c.detailWindow.alphaValue, 1)
        XCTAssertEqual(c.taskPanel?.item.id, "claude")
        slots[1].setAccessibilityFocused(false)
        slots[2].setAccessibilityFocused(true)
        XCTAssertEqual(c.taskPanel?.item.id, "codex")
        XCTAssertTrue(slots[2].accessibilityPerformCancel())
        XCTAssertEqual(c.detailWindow.alphaValue, 0)

        c.setTaskShares(nil)
        XCTAssertFalse((c.boxView.accessibilityLabel() ?? "").contains("여행 앱"))
    }

    /// 초점이 있던 AI를 박스에서 꺼도 마우스로 칸을 옮길 수 있다.
    func test초점이있던AI가사라져도마우스를따른다() throws {
        let c = controller()
        c.boxView.slots[1].setAccessibilityFocused(true)
        c.update(model: BoxModel(rows: [model.rows[0], model.rows[2]]))
        try move(c, toSlot: 0)
        XCTAssertEqual(c.taskPanel?.item.id, "gemini")
        try move(c, toSlot: 1)
        XCTAssertEqual(c.taskPanel?.item.id, "codex")
    }

    /// 계산한 높이가 화면이 실제로 차지하는 높이와 같다. 다르면 아래가 잘리거나 빈다.
    func test장면마다높이가내용과맞다() {
        for name in TaskShareScenes.names {
            let scene = TaskShareScenes.scene(name)!
            let want = DetailBoxView.panelSize(model: scene.model, panel: scene.taskPanel)
            let host = NSHostingView(rootView: DetailBoxView(model: scene.model, panel: scene.taskPanel))
            XCTAssertEqual(host.fittingSize.height, want.height, accuracy: 0.5, name)
            XCTAssertEqual(host.fittingSize.width, want.width, accuracy: 0.5, name)
        }
    }

    func test첫이름만두줄까지낱말사이에서나눈다() {
        let font = TaskPanel.nameFont(emphasized: true)
        XCTAssertEqual(TaskNameLines.split("짧은 이름", font: font, width: 152), ["짧은 이름"])
        let long = "여행 앱 로그인 오류 고치기 — 이메일로 로그인한 뒤"
        let lines = TaskNameLines.split(long, font: font, width: 152)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.joined(separator: " "), long)
        let solid = String(repeating: "가", count: 60)
        XCTAssertEqual(TaskNameLines.split(solid, font: font, width: 152).joined(), solid, "띄어쓰기가 없어도 나눈다")
        let panel = TaskPanel(item: UsageItem(.claude), state: .ready([
            TaskShareRow(name: long, percent: 60), TaskShareRow(name: long, percent: 40),
        ]))
        XCTAssertEqual(panel.rowHeight(0, contentWidth: 260), 38)
        XCTAssertEqual(panel.rowHeight(1, contentWidth: 260), 25)
    }
}
