import AppKit
import TestSupport
import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// 앱이 켜진 채 맥의 시간대가 바뀌면 같은 모델도 다시 그린다. 창은 화면에 올리지 않는다.
@MainActor
final class TimeZoneRedrawTests: XCTestCase {

    /// 이 시험 프로세스의 시간대만 바꾼다(맥의 설정은 그대로다).
    private func 시간대(_ name: String?) {
        if let name { setenv("TZ", name, 1) } else { unsetenv("TZ") }
        NSTimeZone.resetSystemTimeZone()
    }

    private func 그림(_ view: NSView) throws -> Data {
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func test시간대가바뀌면상세의시각도바뀐다() throws {
        let 원래 = ProcessInfo.processInfo.environment["TZ"]
        defer { 시간대(원래) }
        시간대("Asia/Seoul")

        let reset = try XCTUnwrap(ParseSupport.date(fromISO: "2026-03-20T05:42:16Z"))
        let row = ItemRow(item: UsageItem(id: "x", name: "나래", letter: "나"),
                          weekly: LimitReading(window: .weekly, usedPercent: 24, resetsAt: reset))
        let c = BoxWindowController(model: BoxModel(rows: [row]), defaults: MemoryDefaults(), presentOnScreen: false)
        // 켜 두고 쓰던 상태로 만든다. 몇 번 그린 뒤에는 SwiftUI가 값이 같은 뷰를 건너뛰므로,
        // 막 만든 창만 보면 다시 그리지 않는 잘못을 놓친다.
        for _ in 0..<5 {
            c.redraw()
            _ = try 그림(c.detailView)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let 서울 = try 그림(c.detailView)
        XCTAssertEqual(try 그림(c.detailView), 서울, "그대로면 같은 그림이어야 비교할 수 있다")
        XCTAssertEqual(UsageText.resetTime(reset), "03/20 14:42")

        setenv("TZ", "America/New_York", 1)
        XCTAssertEqual(UsageText.resetTime(reset), "03/20 14:42", "알림이 오기 전에는 옛 시간대를 기억한다")
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertEqual(UsageText.resetTime(reset), "03/20 01:42")
        XCTAssertNotEqual(try 그림(c.detailView), 서울, "모델이 같아도 새 시각으로 다시 그려야 한다")
    }

    /// 창이 사라지면 알림도 해제한다. 해제하지 않으면 알림 센터가 토큰을 계속 붙잡는다.
    func test창이사라지면알림을해제한다() {
        weak var 창: BoxWindowController?
        weak var 시간대토큰: NSObjectProtocol?
        weak var 화면토큰: NSObjectProtocol?
        autoreleasepool {
            let c = BoxWindowController(model: BoxModel(rows: []), defaults: MemoryDefaults(), presentOnScreen: false)
            창 = c
            시간대토큰 = c.timeZoneObserver
            화면토큰 = c.screenObserver
            XCTAssertNotNil(시간대토큰)
            XCTAssertNotNil(화면토큰)
        }
        XCTAssertNil(창)
        XCTAssertNil(시간대토큰, "시간대 알림이 아직 등록돼 있다")
        XCTAssertNil(화면토큰, "화면 구성 알림이 아직 등록돼 있다")
    }
}
