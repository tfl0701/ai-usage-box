import AppKit
import UsageBoxCore

/// 평소 칸에서 숫자 대신 그리는 기호.
/// 18×18 안에 선 1.8, 둥근 끝. 좌표는 20 격자에 선 2로 적었고, 18로 줄이면 선이 1.8이 된다.
enum StatusGlyph {

    /// 뒤집힌 뷰(좌상단 원점)에서 부른다. `box`는 28×22 기호 자리.
    static func draw(_ symbol: CompactSymbol, in box: CGRect) {
        let side = CompactMetrics.symbolSize
        let originX = (box.midX - side / 2).rounded()
        let originY = (box.midY - side / 2).rounded()
        let scale = side / 20   // 격자 20 → 18

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: originX + x * scale, y: originY + y * scale)
        }

        let color = symbol == .dots ? CompactColor.loading : CompactColor.symbol

        if symbol == .dots {
            // 가운데 점 세 개. 점 둘레에만 1을 더한다.
            for x in [4.6, 10.0, 15.4] as [CGFloat] {
                let center = point(x, 10)
                let r: CGFloat = 1.5
                let box = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                CompactColor.rim.setFill()
                NSBezierPath(ovalIn: box.insetBy(dx: -1, dy: -1)).fill()
                color.setFill()
                NSBezierPath(ovalIn: box).fill()
            }
            return
        }

        let path = NSBezierPath()
        path.lineWidth = CompactMetrics.symbolLineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        switch symbol {
        case .cross:
            // M5 5 L15 15  M5 15 L15 5
            path.move(to: point(5, 5)); path.line(to: point(15, 15))
            path.move(to: point(5, 15)); path.line(to: point(15, 5))

        case .lock:
            // rect x4 y9 w12 h9 r2  +  M6 9 V6 a4 4 0 0 1 8 0 v3
            let body = CGRect(x: point(4, 9).x, y: point(4, 9).y, width: 12 * scale, height: 9 * scale)
            path.append(NSBezierPath(roundedRect: body, xRadius: 2 * scale, yRadius: 2 * scale))
            let shackle = NSBezierPath()
            shackle.move(to: point(6, 9))
            shackle.line(to: point(6, 6))
            // 반지름 4, 가운데 (10, 6)인 반원. 뒤집힌 좌표라 위쪽 반원을 직접 그린다.
            let center = point(10, 6)
            let radius = 4 * scale
            let steps = 24
            for i in 0...steps {
                let angle = CGFloat.pi * (1 - CGFloat(i) / CGFloat(steps))   // 180° → 0°
                shackle.line(to: CGPoint(x: center.x + cos(angle) * radius, y: center.y - sin(angle) * radius))
            }
            shackle.line(to: point(14, 9))
            path.append(shackle)

        case .clock:
            // circle cx10 cy10 r8  +  M10 5 v5 l3 2
            let circle = CGRect(
                x: point(2, 2).x, y: point(2, 2).y,
                width: 16 * scale, height: 16 * scale
            )
            path.append(NSBezierPath(ovalIn: circle))
            let hands = NSBezierPath()
            hands.move(to: point(10, 5))
            hands.line(to: point(10, 10))
            hands.line(to: point(13, 12))
            path.append(hands)

        case .dots:
            break
        }

        // 같은 경로를 윤곽색 3.8, 전경색 1.8 순으로 긋는다.
        path.lineWidth = CompactMetrics.symbolRimWidth
        CompactColor.rim.setStroke()
        path.stroke()
        path.lineWidth = CompactMetrics.symbolLineWidth
        color.setStroke()
        path.stroke()
    }
}
