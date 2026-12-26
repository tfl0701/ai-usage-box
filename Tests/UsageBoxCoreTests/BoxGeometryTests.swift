import XCTest
@testable import UsageBoxCore

/// 박스와 상세의 크기·자리 계산. 좌상단 원점, 아래가 양수.
final class BoxGeometryTests: XCTestCase {

    private let work = CGSize(width: 1600, height: 900)
    /// 기본으로 켜지는 네 칸 박스.
    private let four = CGSize(width: 280, height: 38)

    // MARK: - 칸 수에 따른 크기

    func test한줄폭은8에68씩더한다() {
        XCTAssertEqual(BoxGeometry.rowWidth(slots: 1), 76)
        XCTAssertEqual(BoxGeometry.rowWidth(slots: 2), 144)
        XCTAssertEqual(BoxGeometry.rowWidth(slots: 4), 280)
        XCTAssertEqual(BoxGeometry.rowWidth(slots: 6), 416)
        XCTAssertEqual(BoxGeometry.rowWidth(slots: 8), 552)
    }

    func test모두끄면AI켜기크기() {
        let l = BoxGeometry.compactLayout(count: 0, workAreaWidth: work.width)
        XCTAssertEqual(l.size, CGSize(width: 88, height: 38))
        XCTAssertEqual(l.perRow, 0)
    }

    func test화면에들어가면한줄로둔다() {
        let l = BoxGeometry.compactLayout(count: 8, workAreaWidth: work.width)
        XCTAssertEqual(l.size, CGSize(width: 552, height: 38))
        XCTAssertEqual(l.rows, 1)
    }

    func test화면폭을넘을때만줄을바꾼다() {
        // 폭 300이면 한 줄에 (300−8)/68 = 4칸.
        let l = BoxGeometry.compactLayout(count: 6, workAreaWidth: 300)
        XCTAssertEqual(l.perRow, 4)
        XCTAssertEqual(l.rows, 2)
        XCTAssertEqual(l.size, CGSize(width: 280, height: 76))
    }

    func test한칸도안들어가면한칸씩줄을쓴다() {
        let l = BoxGeometry.compactLayout(count: 3, workAreaWidth: 40)
        XCTAssertEqual(l.perRow, 1)
        XCTAssertEqual(l.rows, 3)
    }

    // MARK: - 평소 박스 가두기

    func test가장자리를넘으면안으로당긴다() {
        XCTAssertEqual(
            BoxGeometry.clamp(topLeft: CGPoint(x: 1580, y: 890), size: four, workArea: work),
            CGPoint(x: 1320, y: 862)         // 1600−280, 900−38
        )
        XCTAssertEqual(
            BoxGeometry.clamp(topLeft: CGPoint(x: -40, y: -10), size: four, workArea: work),
            CGPoint(x: 0, y: 0)
        )
    }

    func test안에있으면그대로둔다() {
        let p = CGPoint(x: 800, y: 400)
        XCTAssertEqual(BoxGeometry.clamp(topLeft: p, size: four, workArea: work), p)
    }

    func test화면이박스보다좁으면0으로붙인다() {
        let tiny = CGSize(width: 100, height: 20)
        XCTAssertEqual(
            BoxGeometry.clamp(topLeft: CGPoint(x: 50, y: 10), size: four, workArea: tiny),
            CGPoint(x: 0, y: 0)
        )
    }

    func test첫위치는오른쪽위에서양축24안쪽() {
        XCTAssertEqual(BoxGeometry.defaultTopLeft(size: four, workArea: work), CGPoint(x: 1296, y: 24))
    }

    // MARK: - 크기가 변할 때 자리 지키기

    func test오른쪽에붙어있으면오른쪽거리를지킨다() {
        // 오른쪽 가장자리까지 24, 왼쪽까지 1296 → 오른쪽이 가깝다.
        let p = BoxGeometry.preservedTopLeft(
            oldTopLeft: CGPoint(x: 1296, y: 24), oldSize: four,
            newSize: CGSize(width: 552, height: 38), workArea: work
        )
        XCTAssertEqual(p, CGPoint(x: 1024, y: 24))   // 1600 − 24 − 552
    }

    func test왼쪽에붙어있으면왼쪽거리를지킨다() {
        let p = BoxGeometry.preservedTopLeft(
            oldTopLeft: CGPoint(x: 30, y: 500), oldSize: four,
            newSize: CGSize(width: 76, height: 38), workArea: work
        )
        XCTAssertEqual(p, CGPoint(x: 30, y: 500))
    }

    func test거리가같으면왼쪽을기준으로한다() {
        // 양쪽 거리가 660으로 같다.
        let x = (work.width - four.width) / 2
        let p = BoxGeometry.preservedTopLeft(
            oldTopLeft: CGPoint(x: x, y: 100), oldSize: four,
            newSize: CGSize(width: 552, height: 38), workArea: work
        )
        XCTAssertEqual(p.x, x)
    }

    func test커져서넘치면화면안으로당긴다() {
        let p = BoxGeometry.preservedTopLeft(
            oldTopLeft: CGPoint(x: 1500, y: 880), oldSize: CGSize(width: 76, height: 38),
            newSize: CGSize(width: 552, height: 76), workArea: work
        )
        XCTAssertLessThanOrEqual(p.x + 552, work.width)
        XCTAssertLessThanOrEqual(p.y + 76, work.height)
    }

    // MARK: - 상세 자리

    private func detail(_ h: CGFloat) -> CGSize { CGSize(width: 292, height: h) }

    func test아래에자리가있으면아래로() {
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 100, y: 100), compactSize: four,
            detailSize: detail(239), workArea: work
        )
        XCTAssertEqual(p, .below(CGPoint(x: 100, y: 144)))
    }

    func test아래가모자라면위로뒤집는다() {
        // 위로 뒤집으면 y = 850 − 6 − 239, 오른쪽 끝에 맞춰 x = 1600 − 292.
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 1320, y: 850), compactSize: four,
            detailSize: detail(239), workArea: work
        )
        XCTAssertEqual(p, .above(CGPoint(x: 1308, y: 605)))
    }

    func test오른쪽끝에서상세왼쪽을당긴다() {
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 1320, y: 10), compactSize: four,
            detailSize: detail(239), workArea: work
        )
        XCTAssertEqual(p.topLeft.x, 1308)            // 1600 − 292
        XCTAssertEqual(p.topLeft.y, 54)
    }

    func test딱맞는경계는아래쪽을쓴다() {
        let h: CGFloat = 239
        let y = work.height - 44 - h
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 0, y: y), compactSize: four,
            detailSize: detail(h), workArea: work
        )
        XCTAssertEqual(p.topLeft.y, y + 44)

        let p2 = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 0, y: y + 1), compactSize: four,
            detailSize: detail(h), workArea: work
        )
        XCTAssertEqual(p2.topLeft.y, y + 1 - 6 - h)
    }

    func test위아래가좁으면옆에둔다() {
        // 높이 850짜리 상세. 박스를 화면 가운데 두면 위아래 모두 모자란다.
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 100, y: 400), compactSize: four,
            detailSize: detail(850), workArea: work
        )
        guard case .side(let point) = p else { return XCTFail("옆이어야 한다: \(p)") }
        XCTAssertEqual(point.x, 100 + 280 + 6)
        XCTAssertEqual(point.y, work.height - 850)
    }

    func test옆도안되면넓은쪽에서스크롤한다() {
        // 폭을 화면만큼 넓게 잡아 좌우 어디에도 못 넣는다.
        let p = BoxGeometry.detailPlacement(
            compactTopLeft: CGPoint(x: 100, y: 700), compactSize: four,
            detailSize: CGSize(width: 1580, height: 850), workArea: work
        )
        guard case .scroll(_, let h) = p else { return XCTFail("스크롤이어야 한다: \(p)") }
        // 위쪽 여유 694가 아래쪽 156보다 넓다.
        XCTAssertEqual(h, 694)
        XCTAssertEqual(p.topLeft.y, 0)
    }

    // MARK: - 상세 크기

    func test상세폭은최소292이고긴이름만큼넓어진다() {
        XCTAssertEqual(BoxGeometry.detailWidth(longestNameWidth: 50), 292)
        XCTAssertEqual(BoxGeometry.detailWidth(longestNameWidth: 72), 292)
        XCTAssertEqual(BoxGeometry.detailWidth(longestNameWidth: 120), 340)
    }

    func test상세높이는49에줄마다41을더한다() {
        var rows = Provider.defaultEnabled.map {
            ItemRow(item: UsageItem($0), weekly: LimitReading(window: .weekly, usedPercent: 24, resetsAt: nil))
        }
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: rows)), 213)

        rows[0].fiveHour = LimitReading(window: .fiveHour, usedPercent: 41, resetsAt: nil)
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: rows)), 239)

        rows[1].issue = .queryFailed
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: rows)), 261)
    }

    func test줄수가바뀌면상세높이도바뀐다() {
        let one = [ItemRow(item: UsageItem(.gemini),
                           weekly: LimitReading(window: .weekly, usedPercent: 24, resetsAt: nil))]
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: one)), 90)        // 49 + 41
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: [])), 49)
    }

    func test네줄모두5시간과안내면가장높다() {
        let rows = Provider.defaultEnabled.map {
            ItemRow(
                item: UsageItem($0),
                weekly: LimitReading(window: .weekly, usedPercent: 24, resetsAt: nil),
                fiveHour: LimitReading(window: .fiveHour, usedPercent: 24, resetsAt: nil),
                issue: .queryFailed
            )
        }
        XCTAssertEqual(BoxGeometry.detailHeight(for: BoxModel(rows: rows)), 405)
    }
}

/// 작업별 비중을 켠 상세의 칸 고르기와 자리.
final class TaskDetailPlacementTests: XCTestCase {

    private let box = CGSize(width: 280, height: 38)

    private func place(_ x: CGFloat, _ y: CGFloat, area: CGSize, box: CGSize? = nil) -> BoxGeometry.TaskDetailPlacement {
        BoxGeometry.taskDetailPlacement(
            compactTopLeft: CGPoint(x: x, y: y), compactSize: box ?? self.box,
            width: 292, fullHeight: 400, leadOnlyHeight: 300, workArea: area
        )
    }

    func test가장가까운칸을고른다() {
        func slot(_ x: CGFloat, _ y: CGFloat = 10, count: Int = 4) -> Int? {
            BoxGeometry.slotIndex(at: CGPoint(x: x, y: y), count: count, perRow: 4)
        }
        let center = (0..<4).map { BoxGeometry.slotCenterX($0, perRow: 4) }
        XCTAssertEqual(center.map { slot($0) }, [0, 1, 2, 3])
        XCTAssertEqual(slot((center[0] + center[1]) / 2 - 1), 0)
        XCTAssertEqual(slot((center[0] + center[1]) / 2 + 1), 1)
        XCTAssertEqual(slot(0), 0, "왼쪽 여백은 첫 칸")
        XCTAssertEqual(slot(280), 3, "오른쪽 여백은 끝 칸")
        XCTAssertEqual(slot(center[1], 50, count: 6), 5, "둘째 줄")
        XCTAssertEqual(slot(center[3], 50, count: 6), 5, "빈칸에서는 마지막 칸")
        XCTAssertNil(slot(10, count: 0))
    }

    func test박스가운데에맞춰아래에놓는다() {
        let p = place(500, 100, area: CGSize(width: 1440, height: 900), box: CGSize(width: 76, height: 38))
        XCTAssertEqual(p, .init(topLeft: CGPoint(x: 392, y: 144), isAbove: false, leadOnly: false, limit: nil))
    }

    func test아래가모자라면위로뒤집고화면안으로민다() {
        let p = place(1160, 860, area: CGSize(width: 1440, height: 900))
        XCTAssertEqual(p, .init(topLeft: CGPoint(x: 1148, y: 454), isAbove: true, leadOnly: false, limit: nil))
        XCTAssertEqual(place(0, 100, area: CGSize(width: 1440, height: 900)).topLeft.x, 0)
    }

    func test둘다모자라면넓은쪽에1위만남긴다() {
        let below = place(100, 200, area: CGSize(width: 1440, height: 600))
        XCTAssertEqual(below, .init(topLeft: CGPoint(x: 94, y: 244), isAbove: false, leadOnly: true, limit: nil))
        let above = place(100, 350, area: CGSize(width: 1440, height: 600))
        XCTAssertEqual(above, .init(topLeft: CGPoint(x: 94, y: 44), isAbove: true, leadOnly: true, limit: nil))
        let tiny = place(100, 200, area: CGSize(width: 1440, height: 400))
        XCTAssertEqual(tiny, .init(topLeft: CGPoint(x: 94, y: 0), isAbove: true, leadOnly: true, limit: 194))
    }
}
