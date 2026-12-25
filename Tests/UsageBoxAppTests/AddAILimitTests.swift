import XCTest
import UsageBoxCore
@testable import UsageBoxApp

/// «다른 AI 추가» 창이 한도를 어떻게 알리는지. 창을 띄우지 않고 모델만 본다.
@MainActor
final class AddAILimitTests: XCTestCase {

    func test자리가남으면버튼은추가하고켜기다() {
        let m = AddAIModel(isNameTaken: { _ in false }, boxIsFull: false)
        XCTAssertEqual(m.saveButtonTitle, "추가하고 켜기")
        XCTAssertNil(m.limitNotice, "자리가 남으면 안내를 띄우지 않는다")
    }

    func test한도가차면버튼은추가이고안내를보인다() {
        let m = AddAIModel(isNameTaken: { _ in false }, boxIsFull: true)
        XCTAssertEqual(m.saveButtonTitle, "추가")
        XCTAssertEqual(m.limitNotice,
                       "이미 4개가 켜져 있어 꺼진 상태로 추가합니다. 하나를 끄고 켜세요.")
    }

    /// 창이 열린 사이 사용자가 하나를 꺼도 버튼과 안내가 따라온다.
    func test창이열린사이켠수가바뀌면따라간다() {
        let m = AddAIModel(isNameTaken: { _ in false }, boxIsFull: true)
        XCTAssertEqual(m.saveButtonTitle, "추가")
        m.boxIsFull = false
        XCTAssertEqual(m.saveButtonTitle, "추가하고 켜기")
        XCTAssertNil(m.limitNotice)
    }
}
