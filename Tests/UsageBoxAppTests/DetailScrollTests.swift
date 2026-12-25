import AppKit
import TestSupport
import XCTest
import UsageBoxCore
@testable import UsageBoxApp

/// 상세가 화면에 다 안 들어갈 때 박스 위 휠로 본문을 미는 길. 창은 띄우지 않는다.
@MainActor
final class DetailScrollTests: XCTestCase {

    private func model(_ n: Int) -> BoxModel {
        let rows = (0..<n).map { i -> ItemRow in
            let item = UsageItem(
                id: "x\(i)", name: "항목 \(i)", letter: "X",
                probe: CustomProbe(executable: "/bin/echo", arguments: [], weeklyPercentPath: "a")
            )
            return ItemRow(item: item, isLoading: true)
        }
        return BoxModel(rows: rows)
    }

    /// 높이 제한이 걸리면 밀 수 있는 양이 생긴다. 제한이 없으면 0이다.
    func test밀수있는양() {
        let m = model(6)
        let full = BoxMetrics.height(for: m)
        XCTAssertEqual(DetailBoxView.scrollRange(model: m, maxHeight: nil), 0)
        XCTAssertEqual(DetailBoxView.scrollRange(model: m, maxHeight: full - 40), 40, accuracy: 0.01)
        XCTAssertEqual(DetailBoxView.scrollRange(model: m, maxHeight: full + 40), 0,
                       "다 들어가면 밀 것이 없다")
    }

    /// **박스 위 휠 입력이 밖으로 전달된다.**
    /// 상세 창은 마우스를 받지 않으므로, 이 길이 없으면 스크롤 자체가 불가능하다.
    func test박스위휠이전달된다() throws {
        let view = BoxEventView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        var got: [CGFloat] = []
        view.onScroll = { got.append($0) }

        let cg = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -30, wheel2: 0, wheel3: 0
        ))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        view.scrollWheel(with: event)

        XCTAssertEqual(got.count, 1, "휠 입력을 받아 넘겨야 한다")
        XCTAssertLessThan(got.first ?? 0, 0, "아래로 굴린 값이 그대로 와야 한다")
    }
}

/// 메뉴 열고 닫힘을 **메뉴 대리자 한곳**에서 받는지. 창은 화면에 올리지 않는다.
@MainActor
final class MenuOpenTests: XCTestCase {

    /// 어느 길로 열든 AppKit은 메뉴 대리자를 부른다.
    /// 고치기 전에는 뷰의 `willOpenMenu`에만 걸어 둬서, 오른쪽 누르기 말고는
    /// «메뉴가 열렸다»를 놓쳐 메뉴 위로 상세가 떴다.
    func test메뉴대리자가열고닫힘을받는다() throws {
        let item = UsageItem(
            id: "a", name: "a", letter: "A",
            probe: CustomProbe(executable: "/bin/echo", arguments: [], weeklyPercentPath: "a")
        )
        let c = BoxWindowController(
            model: BoxModel(rows: [ItemRow(item: item, isLoading: true)]),
            defaults: MemoryDefaults(),
            presentOnScreen: false
        )
        let menu = NSMenu()
        c.menu = menu

        let delegate = try XCTUnwrap(menu.delegate, "메뉴에 대리자가 매여 있어야 한다")
        XCTAssertFalse(c.menuOpen)

        delegate.menuWillOpen?(menu)
        XCTAssertTrue(c.menuOpen, "어느 길로 열어도 메뉴가 열린 줄 알아야 한다")

        delegate.menuDidClose?(menu)
        XCTAssertFalse(c.menuOpen, "닫히면 풀려야 한다")
    }
}
