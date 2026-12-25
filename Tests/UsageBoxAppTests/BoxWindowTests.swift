import AppKit
import TestSupport
import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// 창을 **화면에 올리지 않고** 자리·크기·마우스 네모를 잰다.
@MainActor
final class BoxWindowTests: XCTestCase {

    private func defaults() -> UserDefaults { MemoryDefaults() }

    private func model(_ count: Int) -> BoxModel {
        BoxModel(rows: (0..<count).map { i in
            ItemRow(
                item: UsageItem(id: "i\(i)", name: "이름\(i)", letter: "가"),
                weekly: LimitReading(window: .weekly, usedPercent: 28, resetsAt: nil),
                fiveHour: nil, issue: nil, lastSuccessAt: Date(), isLoading: false
            )
        })
    }

    /// 지금 화면에서 두 줄이 되는 가장 적은 칸 수.
    private func countForTwoRows() -> Int {
        let width = (NSScreen.main?.visibleFrame.width) ?? 1920
        for n in 2...200 where BoxGeometry.compactLayout(count: n, workAreaWidth: width).rows >= 2 {
            return n
        }
        return 0
    }

    private func controller(_ count: Int, _ d: UserDefaults) -> BoxWindowController {
        BoxWindowController(model: model(count), defaults: d, presentOnScreen: false)
    }

    /// 줄 수가 바뀌어도 박스 **윗변은 제자리**다.
    ///
    /// 고치기 전에는 바꾼 **뒤**의 크기로 옛 자리를 계산해, 한 줄 높이(38pt)만큼
    /// 위로 튀어 올랐다.
    func test줄수가바뀌어도윗변이제자리다() throws {
        let n = countForTwoRows()
        try XCTSkipIf(n == 0, "이 화면에서는 두 줄이 되지 않는다")

        let d = defaults()
        let c = controller(1, d)
        let before = c.boxScreenFrame
        c.update(model: model(n))
        let after = c.boxScreenFrame

        XCTAssertGreaterThan(after.height, before.height, "줄이 늘어 키가 커야 한다")
        XCTAssertEqual(after.maxY, before.maxY, accuracy: 0.5,
                       "윗변은 그대로여야 한다(아래로만 자란다)")
    }

    /// 창·그림·마우스 네모가 한 크기로 움직인다.
    func test창과박스네모가함께커진다() throws {
        let n = countForTwoRows()
        try XCTSkipIf(n == 0, "이 화면에서는 두 줄이 되지 않는다")

        let d = defaults()
        let c = controller(1, d)
        c.update(model: model(n))

        let margin = CompactMetrics.shadowMargin
        XCTAssertEqual(c.panelFrame.width, c.boxScreenFrame.width + margin * 2, accuracy: 0.5)
        XCTAssertEqual(c.panelFrame.height, c.boxScreenFrame.height + margin * 2, accuracy: 0.5)
        XCTAssertEqual(c.hitRect.size, c.boxScreenFrame.size, "누르는 네모도 같은 크기")
    }

    /// 모니터 배치가 바뀌었을 때도 창 크기를 함께 맞춘다.
    ///
    /// 고치기 전에는 칸 수만 바꾸고 창·마우스 네모는 옛 크기로 남았다.
    func test화면바뀜알림뒤에도창크기가맞는다() throws {
        let n = countForTwoRows()
        try XCTSkipIf(n == 0, "이 화면에서는 두 줄이 되지 않는다")

        let d = defaults()
        let c = controller(n, d)
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        // 알림은 main 큐로 간다. 한 바퀴 돌려 준다.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let margin = CompactMetrics.shadowMargin
        XCTAssertEqual(c.panelFrame.height, c.boxScreenFrame.height + margin * 2, accuracy: 0.5,
                       "창이 박스보다 작거나 크면 잘리거나 빈자리가 생긴다")
        XCTAssertEqual(c.hitRect.size, c.boxScreenFrame.size)
    }

    /// 박스 네모가 바뀌면 추적 영역도 따라온다.
    ///
    /// 고치기 전에는 frame을 고친 **뒤** boxRect를 대입해, 추적 영역이 옛 네모에
    /// 머물러 새 칸에서 마우스 올림이 안 먹었다.
    func test박스네모가바뀌면추적영역도바뀐다() {
        let view = BoxEventView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.boxRect = CGRect(x: 12, y: 12, width: 60, height: 38)
        XCTAssertTrue(view.trackingAreas.contains { $0.rect == view.boxRect },
                      "첫 네모가 추적 영역에 있어야 한다")

        view.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        view.boxRect = CGRect(x: 12, y: 12, width: 260, height: 38)
        XCTAssertTrue(view.trackingAreas.contains { $0.rect == view.boxRect },
                      "바뀐 네모가 추적 영역에 있어야 한다")
        XCTAssertFalse(view.trackingAreas.contains { $0.rect.width == 60 },
                       "옛 네모는 남으면 안 된다")
    }

    /// 모두 껐을 때 마우스 없이도 메뉴를 열 수 있다(접근성 누름).
    func test접근성누름으로메뉴를연다() {
        let view = BoxEventView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.boxRect = CGRect(x: 12, y: 12, width: 60, height: 38)
        XCTAssertTrue(view.isAccessibilityElement(), "접근성에 보여야 한다")
        XCTAssertEqual(view.accessibilityRole(), .button)
        // 메뉴가 없으면 거짓, 있으면 참을 돌려준다.
        XCTAssertFalse(view.accessibilityPerformPress())
    }
}

/// 배경 조절 슬라이더. 창을 띄우지 않고 손잡이 값만 본다.
@MainActor
final class StepSliderTests: XCTestCase {

    /// 끄는 동안에도 손잡이가 5단계 위에 선다.
    /// 고치기 전에는 손잡이만 아무 데나 서고 숫자는 반올림돼 둘이 어긋났다.
    func test손잡이가단계위에선다() {
        var 받은값: Double?
        let coordinator = StepSlider.Coordinator(set: { 받은값 = $0 }, step: 5)
        let slider = NSSlider()
        slider.minValue = 0
        slider.maxValue = 95
        slider.doubleValue = 47.9

        coordinator.changed(slider)

        XCTAssertEqual(slider.doubleValue, 50, "손잡이가 단계 위로 간다")
        XCTAssertEqual(받은값, 50, "모델에도 같은 값이 간다")
    }

    /// 범위 밖으로 넘어가지 않는다.
    func test범위를넘지않는다() {
        var 받은값: Double?
        let coordinator = StepSlider.Coordinator(set: { 받은값 = $0 }, step: 5)
        let slider = NSSlider()
        slider.minValue = 0
        slider.maxValue = 95
        slider.doubleValue = 94.6
        coordinator.changed(slider)
        XCTAssertEqual(받은값, 95)

        slider.doubleValue = 0.4
        coordinator.changed(slider)
        XCTAssertEqual(받은값, 0)
    }

    /// 화면에서 넘겨주던 `Int(...)` 버림도 없어졌는지 모델 쪽에서 함께 본다.
    func test값을버리지않고반올림한다() {
        let model = BackgroundModel(settings: .default, reduceTransparency: false)
        model.setBrightness(Int(47.9.rounded()))
        XCTAssertEqual(model.settings.brightness, 50, "47.9는 50으로 간다(45가 아니다)")
    }
}
