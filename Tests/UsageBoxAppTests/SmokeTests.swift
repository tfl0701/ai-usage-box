import XCTest
@testable import UsageBoxApp

final class SmokeTests: XCTestCase {
    func test앱대상을시험에서불러올수있다() {
        XCTAssertEqual(CompactMetrics.slotWidth, 68)
    }
}
