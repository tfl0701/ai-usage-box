import XCTest
import UsageBoxCore
@testable import UsageBoxApp

/// 화면 갱신 문지기. 창을 띄우지 않고 시험한다.
@MainActor
final class ModelPresenterTests: XCTestCase {

    private func model(_ id: String, revision: Int) -> BoxModel {
        let item = UsageItem(
            id: id, name: id, letter: String(id.prefix(1)),
            probe: CustomProbe(executable: "/bin/echo", arguments: [], weeklyPercentPath: "a")
        )
        return BoxModel(rows: [ItemRow(item: item, isLoading: true)], revision: revision)
    }

    /// **옛 판은 그리지 않는다.** await 사이에 차례가 뒤바뀌어도 새 판이 남는다.
    func test옛판은그리지않는다() {
        let presenter = ModelPresenter()
        var drawn: [String] = []
        presenter.draw = { drawn.append($0.rows.first?.item.id ?? "") }

        presenter.present(model("new", revision: 5))
        presenter.present(model("old", revision: 3))

        XCTAssertEqual(drawn, ["new"], "번호가 낮은 옛 판은 버려야 한다")
        XCTAssertEqual(presenter.revision, 5)
    }

    /// 같은 번호는 그린다. 명령 없이 시각만 다시 계산한 판도 반영돼야 한다.
    func test같은번호는그린다() {
        let presenter = ModelPresenter()
        var count = 0
        presenter.draw = { _ in count += 1 }

        presenter.present(model("a", revision: 2))
        presenter.present(model("a", revision: 2))

        XCTAssertEqual(count, 2, "시각만 바뀐 같은 판도 그려야 한다")
    }

    /// 새 판은 번호가 올라가는 대로 이어서 그린다.
    func test새판은이어서그린다() {
        let presenter = ModelPresenter()
        var revisions: [Int] = []
        presenter.draw = { revisions.append($0.revision) }

        presenter.present(model("a", revision: 1))
        presenter.present(model("a", revision: 2))
        presenter.present(model("a", revision: 1))   // 늦게 온 옛 판
        presenter.present(model("a", revision: 3))

        XCTAssertEqual(revisions, [1, 2, 3])
    }
}
