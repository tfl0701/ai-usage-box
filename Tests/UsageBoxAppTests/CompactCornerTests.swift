import AppKit
import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// 평소 박스를 창 없이 그려 화소를 재는 도움틀.
///
/// `--snapshot`이 쓰는 `SnapshotCommand.render`를 그대로 불러, 우리가 눈으로
/// 맞대는 그림과 **같은 길**로 굽는다. 박스만 따로 구우면 레이어를 거치지
/// 않아 모서리에서 몸체가 새는 결함이 나타나지 않는다.
@MainActor
enum Rasterizer {

    enum Backdrop {
        case white, black
        var scene: SnapshotBackdrop { self == .white ? .white : .black }
        var luminance: Double { self == .white ? 255 : 0 }
    }

    static func pixels(
        settings: BackgroundSettings,
        over backdrop: Backdrop,
        rows: [ItemRow] = BackgroundSamples.rows(),
        fallbackMarks: Bool = true
    ) -> Raster? {
        let scene = SnapshotScene(
            model: BoxModel(rows: rows),
            fallbackMarks: fallbackMarks,
            background: settings,
            backdrop: backdrop.scene
        )
        guard let data = SnapshotCommand.render(scene),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        // 그림의 여백은 20, 박스는 거기서 시작한다.
        let size = CompactBoxView(model: scene.model, slotsPerRow: 0).boxSize
        let box = CGRect(x: 20, y: 20, width: size.width, height: size.height)
        return Raster(rep: rep, boxRect: box, backdrop: backdrop.luminance)
    }

    struct Raster {
        let rep: NSBitmapImageRep
        /// 그림 안에서 박스가 차지한 네모(좌상단 원점).
        let boxRect: CGRect
        /// 뒤에 깔린 바탕의 밝기.
        let backdrop: Double

        func luminance(x: Int, y: Int) -> Double {
            guard let c = rep.colorAt(x: x, y: y) else { return .nan }
            return (0.2126 * Double(c.redComponent)
                  + 0.7152 * Double(c.greenComponent)
                  + 0.0722 * Double(c.blueComponent)) * 255
        }

        func brightest(in rect: CGRect) -> Double {
            var highest = -Double.infinity
            for x in Int(rect.minX)..<Int(rect.maxX) {
                for y in Int(rect.minY)..<Int(rect.maxY) {
                    highest = max(highest, luminance(x: x, y: y))
                }
            }
            return highest
        }

        func darkest(in rect: CGRect) -> Double {
            var lowest = Double.infinity
            for x in Int(rect.minX)..<Int(rect.maxX) {
                for y in Int(rect.minY)..<Int(rect.maxY) {
                    lowest = min(lowest, luminance(x: x, y: y))
                }
            }
            return lowest
        }
    }
}

/// 투명할 때 둥근 모서리에 **몸체가 새어** 검은 점선처럼 남던 결함의 회귀 시험.
///
/// 그림자를 «바깥만» 남기려고 둥근 사각형 밖으로 오려 냈는데, 곡선의 반투명
/// 화소에서는 오려 내기 0.5 × 채우기 0.5 = 0.25만큼 불투명 검정이 남았다.
/// 95% 투명·밝기 100·흰 바탕에서 윗변은 254인데 네 모서리만 193이었다.
@MainActor
final class CompactCornerTests: XCTestCase {

    /// 네 모서리에서 **둥근 선 바깥**에 있는 화소들.
    ///
    /// 새던 화소는 꼭짓점이 아니라 호 위에 있었으므로 모서리 사분면 전체를 보되,
    /// 마크·숫자가 섞이지 않게 둥근 선 밖만 고른다. 사분면 안에서만 거리를 재야
    /// 한다. 박스 한가운데도 모서리 중심에서는 멀기 때문이다.
    private func cornerOutsidePoints(_ box: CGRect) -> [(String, [(Int, Int)])] {
        let r = Int(CompactMetrics.cornerRadius)
        let x0 = Int(box.minX), y0 = Int(box.minY)
        let x1 = Int(box.maxX) - 1, y1 = Int(box.maxY) - 1
        let 모서리: [(String, [Int], [Int], CGPoint)] = [
            ("왼위", Array(x0...(x0 + r)), Array(y0...(y0 + r)),
             CGPoint(x: box.minX + CGFloat(r), y: box.minY + CGFloat(r))),
            ("오른위", Array((x1 - r)...x1), Array(y0...(y0 + r)),
             CGPoint(x: box.maxX - CGFloat(r), y: box.minY + CGFloat(r))),
            ("왼아래", Array(x0...(x0 + r)), Array((y1 - r)...y1),
             CGPoint(x: box.minX + CGFloat(r), y: box.maxY - CGFloat(r))),
            ("오른아래", Array((x1 - r)...x1), Array((y1 - r)...y1),
             CGPoint(x: box.maxX - CGFloat(r), y: box.maxY - CGFloat(r))),
        ]
        return 모서리.map { 이름, xs, ys, c in
            var pts: [(Int, Int)] = []
            for x in xs {
                for y in ys {
                    // 화소 가운데가 둥근 선 밖인 곳만. 반 화소 여유를 둔다.
                    let d = hypot(Double(x) + 0.5 - Double(c.x), Double(y) + 0.5 - Double(c.y))
                    if d > Double(r) + 0.5 { pts.append((x, y)) }
                }
            }
            return (이름, pts)
        }
    }

    private func raster(_ s: BackgroundSettings,
                        over backdrop: Rasterizer.Backdrop) -> Rasterizer.Raster? {
        Rasterizer.pixels(settings: s, over: backdrop)
    }

    /// 보고된 그대로 밝기를 잰다. 모서리는 곡선 바깥이라 바탕이 비쳐야 하고,
    /// 바탕과 박스 가장자리 **둘 중 어두운 쪽보다 더 어두울 수 없다**.
    /// 새던 때는 흰 바탕·기본값에서 가장자리 241.6, 바탕 255인데 모서리가 190이었다.
    func test흰바탕에서모서리가바탕보다어둡지않다() {
        for (t, b, 이름) in [(95, 100, "투명95·밝기100"), (95, 50, "투명95·밝기50"),
                           (95, 0, "투명95·밝기0"), (80, 85, "기본값"),
                           (50, 100, "투명50·밝기100"), (50, 0, "투명50·밝기0")] {
            guard let r = raster(BackgroundSettings(transparency: t, brightness: b),
                                 over: .white) else { return XCTFail("그리지 못했다") }
            let edge = r.luminance(x: Int(r.boxRect.midX), y: Int(r.boxRect.minY))
            let 바닥 = min(255, edge) - 3
            for (자리, 띠) in cornerOutsidePoints(r.boxRect) {
                let corner = 띠.map { r.luminance(x: $0.0, y: $0.1) }.min() ?? 255
                XCTAssertGreaterThanOrEqual(corner, 바닥,
                    "\(이름) \(자리): 모서리 \(String(format: "%.1f", corner))가 바탕 255·가장자리 \(String(format: "%.1f", edge))보다 어둡다")
            }
        }
    }

    /// 검은 바탕에서는 거꾸로, 모서리가 바탕과 가장자리 중 밝은 쪽보다 밝을 수 없다.
    func test검은바탕에서모서리가바탕보다밝지않다() {
        for (t, b, 이름) in [(95, 100, "투명95·밝기100"), (95, 0, "투명95·밝기0"),
                           (80, 85, "기본값"), (50, 100, "투명50·밝기100")] {
            guard let r = raster(BackgroundSettings(transparency: t, brightness: b),
                                 over: .black) else { return XCTFail("그리지 못했다") }
            let edge = r.luminance(x: Int(r.boxRect.midX), y: Int(r.boxRect.minY))
            let 천장 = max(0, edge) + 3
            for (자리, 띠) in cornerOutsidePoints(r.boxRect) {
                let corner = 띠.map { r.luminance(x: $0.0, y: $0.1) }.max() ?? 0
                XCTAssertLessThanOrEqual(corner, 천장,
                    "\(이름) \(자리): 모서리 \(String(format: "%.1f", corner))가 바탕 0·가장자리 \(String(format: "%.1f", edge))보다 밝다")
            }
        }
    }

    /// 가장 센 지표. 95% 투명에서는 선도 바탕도 거의 안 보이므로 모서리 사분면의
    /// **모든** 화소(곡선의 반투명 띠까지)가 가장자리만큼 밝아야 한다.
    /// 새던 때는 흰 바탕·밝기100에서 가장자리 254인데 띠에 193짜리 화소가 있었다.
    func test투명95에서모서리띠에어두운화소가없다() {
        for b in [0, 50, 100] {
            guard let r = raster(BackgroundSettings(transparency: 95, brightness: b),
                                 over: .white) else { return XCTFail("그리지 못했다") }
            let edge = r.luminance(x: Int(r.boxRect.midX), y: Int(r.boxRect.minY))
            let 바닥 = min(255, edge) - 3
            for (자리, 띠) in cornerBand(r.boxRect) {
                let dark = 띠.map { r.luminance(x: $0.0, y: $0.1) }.min() ?? 255
                XCTAssertGreaterThanOrEqual(dark, 바닥,
                    "밝기 \(b) \(자리): 띠 안 가장 어두운 화소 \(String(format: "%.1f", dark))가 가장자리 \(String(format: "%.1f", edge))보다 어둡다")
            }
        }
    }

    /// 둥근 선을 감싼 폭 3의 띠. 반투명 화소가 모두 여기 든다.
    ///
    /// 마크는 칸 왼쪽 끝에서 위아래 6을 띄우고 시작하므로, 띠 가운데 **위아래
    /// 6줄**만 본다. 그래야 마크·숫자가 섞이지 않는다. 새던 화소(21, 25)도
    /// 이 안에 든다.
    private func cornerBand(_ box: CGRect) -> [(String, [(Int, Int)])] {
        let r = Double(CompactMetrics.cornerRadius)
        let 중심: [(String, CGPoint)] = [
            ("왼위", CGPoint(x: box.minX + CGFloat(r), y: box.minY + CGFloat(r))),
            ("오른위", CGPoint(x: box.maxX - CGFloat(r), y: box.minY + CGFloat(r))),
            ("왼아래", CGPoint(x: box.minX + CGFloat(r), y: box.maxY - CGFloat(r))),
            ("오른아래", CGPoint(x: box.maxX - CGFloat(r), y: box.maxY - CGFloat(r))),
        ]
        return 중심.map { 이름, c in
            var pts: [(Int, Int)] = []
            for x in Int(c.x - CGFloat(r) - 2)...Int(c.x + CGFloat(r) + 2) {
                for y in Int(c.y - CGFloat(r) - 2)...Int(c.y + CGFloat(r) + 2) {
                    let d = hypot(Double(x) + 0.5 - Double(c.x), Double(y) + 0.5 - Double(c.y))
                    let 가장자리줄 = y <= Int(box.minY) + 5 || y >= Int(box.maxY) - 6
                    if d >= r - 1.5 && d <= r + 1.5 && 가장자리줄 { pts.append((x, y)) }
                }
            }
            return (이름, pts)
        }
    }

    /// 그림자는 그대로 남아야 한다. 투명도 0이면 박스 아래가 바탕보다 어둡다.
    func test그림자는박스아래에그대로남는다() {
        guard let r = raster(BackgroundSettings(transparency: 0, brightness: 100),
                             over: .white) else { return XCTFail("그리지 못했다") }
        let below = r.luminance(x: Int(r.boxRect.midX), y: Int(r.boxRect.maxY) + 1)
        XCTAssertLessThan(below, 250, "박스 바로 아래에 그림자가 보여야 한다")
        let far = r.luminance(x: Int(r.boxRect.midX), y: Int(r.boxRect.maxY) + 12)
        XCTAssertGreaterThan(far, 254, "멀리 떨어지면 그림자가 없다")
    }

    /// 몸체를 그림 밖으로 보내는 수법이 가로로 샜는지도 본다.
    func test박스옆에는몸체가남지않는다() {
        guard let r = raster(BackgroundSettings(transparency: 95, brightness: 0),
                             over: .white) else { return XCTFail("그리지 못했다") }
        let left = CGRect(x: 0, y: 0, width: r.boxRect.minX, height: CGFloat(r.rep.pixelsHigh))
        XCTAssertGreaterThan(r.darkest(in: left), 230, "박스 왼쪽에 몸체가 샜다")
    }
}

/// 마크 글자 타일은 밝기를 따라가지 않는다. 흰 글자가 늘 읽혀야 한다.
final class MarkTileTests: XCTestCase {
    func test어느밝기에서도같은색을쓴다() {
        for b in stride(from: 0, through: 100, by: 5) {
            let p = BoxPalette.make(BackgroundSettings(transparency: 80, brightness: b))
            XCTAssertEqual(p.markTile.hex, 0x405164, "밝기 \(b)")
        }
    }
}

@MainActor
final class MutedSlotTests: XCTestCase {
    private func darkness(_ failure: FailureKind?, fallbackMarks: Bool) throws -> (mark: Double, value: Double) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let weekly = LimitReading(window: .weekly, usedPercent: 62, resetsAt: now.addingTimeInterval(3600))
        let state = ProviderState(readings: [weekly], lastSuccessAt: now, lastFailure: failure)
        let row = StateMapper.row(item: UsageItem(.grok), state: state, now: now, policy: .default)
        let settings = BackgroundSettings(transparency: 0, brightness: 100)
        let r = try XCTUnwrap(Rasterizer.pixels(settings: settings, over: .white, rows: [row], fallbackMarks: fallbackMarks))
        let left = r.boxRect.minX, top = r.boxRect.minY
        return (
            r.darkest(in: CGRect(x: left + 12, y: top + 10, width: 16, height: 18)),
            r.darkest(in: CGRect(x: left + 38, y: top + 8, width: 30, height: 22))
        )
    }

    func test조회에실패한칸은아이콘과숫자가함께흐려진다() throws {
        for fallback in [true, false] {
            let normal = try darkness(nil, fallbackMarks: fallback)
            let failed = try darkness(.badOutput, fallbackMarks: fallback)
            XCTAssertGreaterThan(failed.mark, normal.mark + 50, "글자 아이콘 \(fallback)")
            XCTAssertGreaterThan(failed.value, normal.value + 30)
            XCTAssertLessThan(failed.value, 150)
        }
    }

    func test로그인이필요한칸의아이콘은흐려지지않는다() throws {
        for fallback in [true, false] {
            let normal = try darkness(nil, fallbackMarks: fallback)
            XCTAssertEqual(try darkness(.needsLogin, fallbackMarks: fallback).mark, normal.mark, accuracy: 1)
        }
    }
}
