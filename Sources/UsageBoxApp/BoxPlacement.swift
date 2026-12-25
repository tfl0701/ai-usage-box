import AppKit
import UsageBoxCore

/// 한 화면의 작업 영역. AppKit 좌표(왼쪽 아래 원점)와
/// 자리 계산(BoxGeometry)이 쓰는 좌상단 원점 좌표를 오간다.
struct WorkArea {
    let visibleFrame: CGRect

    var size: CGSize { visibleFrame.size }

    /// 박스 좌상단(AppKit 좌표) → 작업 영역 좌상단 기준 좌표.
    func toLocal(screenTopLeft p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - visibleFrame.minX, y: visibleFrame.maxY - p.y)
    }

    /// 작업 영역 좌상단 기준 좌표 → 박스 좌상단(AppKit 좌표).
    func toScreen(localTopLeft p: CGPoint) -> CGPoint {
        CGPoint(x: visibleFrame.minX + p.x, y: visibleFrame.maxY - p.y)
    }
}

/// 평소 박스를 화면 어디에 둘지. 저장·복원·화면 밖 되돌리기.
enum BoxPlacement {
    static let positionKey = "boxTopLeft"

    /// 박스 네모가 가장 많이 걸친 화면. 어디에도 안 걸치면 nil.
    static func bestScreen(for boxFrame: CGRect) -> NSScreen? {
        var best: (NSScreen, CGFloat)?
        for screen in NSScreen.screens {
            let area = screen.visibleFrame.intersection(boxFrame)
            guard !area.isNull else { continue }
            let size = area.width * area.height
            guard size > 0 else { continue }
            if best == nil || size > best!.1 { best = (screen, size) }
        }
        return best?.0
    }

    static func mainWorkArea() -> WorkArea {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        return WorkArea(visibleFrame: vf)
    }

    /// 첫 위치: 주 화면 작업 영역 오른쪽 위에서 양축 24 안쪽. AppKit 좌표의 박스 좌상단.
    static func defaultTopLeft(size: CGSize) -> CGPoint {
        let work = mainWorkArea()
        return work.toScreen(localTopLeft: BoxGeometry.defaultTopLeft(size: size, workArea: work.size))
    }

    /// 사용자가 끌어서 옮겨 둔 자리. 없으면 nil.
    static func savedTopLeft(defaults: UserDefaults) -> CGPoint? {
        guard let s = defaults.string(forKey: positionKey) else { return nil }
        let p = NSPointFromString(s)
        return p == .zero ? nil : p
    }

    static func save(topLeft: CGPoint, defaults: UserDefaults) {
        defaults.set(NSStringFromPoint(topLeft), forKey: positionKey)
    }

    /// 저장한 좌상단을 복원하되 작업 영역에 맞추고, 모니터가 사라졌으면 첫 위치를 쓴다.
    static func startingTopLeft(defaults: UserDefaults, size: CGSize) -> CGPoint {
        guard let saved = savedTopLeft(defaults: defaults) else { return defaultTopLeft(size: size) }
        let frame = boxFrame(topLeft: saved, size: size)
        guard let screen = bestScreen(for: frame) else { return defaultTopLeft(size: size) }
        return clamped(topLeft: saved, size: size, on: screen)
    }

    static func boxFrame(topLeft: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
    }

    /// 작업 영역 안으로 맞춘 박스 좌상단(AppKit 좌표).
    static func clamped(topLeft: CGPoint, size: CGSize, on screen: NSScreen? = nil) -> CGPoint {
        let frame = boxFrame(topLeft: topLeft, size: size)
        let target = screen ?? bestScreen(for: frame) ?? NSScreen.main ?? NSScreen.screens.first
        guard let vf = target?.visibleFrame else { return topLeft }
        let work = WorkArea(visibleFrame: vf)
        let local = BoxGeometry.clamp(
            topLeft: work.toLocal(screenTopLeft: topLeft), size: size, workArea: work.size
        )
        return work.toScreen(localTopLeft: local)
    }

    /// 칸 수가 바뀌어 크기가 변할 때, 가까운 좌우 가장자리까지의 거리와 위쪽 위치를 지킨다.
    static func resized(topLeft: CGPoint, from oldSize: CGSize, to newSize: CGSize,
                        on screen: NSScreen? = nil) -> CGPoint {
        let frame = boxFrame(topLeft: topLeft, size: oldSize)
        let target = screen ?? bestScreen(for: frame) ?? NSScreen.main ?? NSScreen.screens.first
        guard let vf = target?.visibleFrame else { return topLeft }
        let work = WorkArea(visibleFrame: vf)
        let local = BoxGeometry.preservedTopLeft(
            oldTopLeft: work.toLocal(screenTopLeft: topLeft), oldSize: oldSize,
            newSize: newSize, workArea: work.size
        )
        return work.toScreen(localTopLeft: local)
    }
}
