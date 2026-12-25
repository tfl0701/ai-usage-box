import AppKit
import CoreText
import UsageBoxCore

/// 평소 박스의 글자는 **배경 한 장** 위에 바로 올린다.
/// 숫자 뒤에 면을 깔지 않고, 글리프 경로에 윤곽선을 먼저 그어 어떤 바탕에서도 읽히게 한다.
enum GlyphOutline {

    /// 윤곽선 폭을 글자마다 달리 주기 위한 표시. 값은 CGFloat.
    static let widthKey = NSAttributedString.Key("usageBoxRimWidth")

    /// 숫자의 윤곽 폭. 바깥에 1.25가 남는다.
    static let numberWidth: CGFloat = 2.5
    /// % 기호의 윤곽 폭.
    static let percentWidth: CGFloat = 2

    /// 글리프 하나치 경로와 그 색·윤곽 폭.
    struct Piece {
        var path: CGPath
        var color: NSColor
        var rimWidth: CGFloat
    }

    /// 한 줄을 글리프 경로로 바꾼다. 뒤집힌 뷰(좌상단 원점)의 좌표로 돌려준다.
    /// `origin`은 줄의 왼쪽 기준선 자리다.
    static func pieces(of line: CTLine, at origin: CGPoint) -> [Piece] {
        var out: [Piece] = []
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]

        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary
            guard let font = attrs[kCTFontAttributeName as String] else { continue }
            let ctFont = font as! CTFont
            let color = (attrs[NSAttributedString.Key.foregroundColor.rawValue] as? NSColor) ?? .white
            let rimWidth = (attrs[widthKey.rawValue] as? CGFloat) ?? numberWidth

            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var points = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &points)

            let combined = CGMutablePath()
            var any = false
            for i in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) else { continue }
                // 글리프 경로는 위로 자라므로 뒤집힌 뷰에서는 y를 뒤집는다.
                let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                          tx: origin.x + points[i].x,
                                          ty: origin.y + points[i].y)
                combined.addPath(glyph, transform: t)
                any = true
            }
            if any { out.append(Piece(path: combined, color: color, rimWidth: rimWidth)) }
        }
        return out
    }

    /// 윤곽을 **모두** 먼저 긋고 글자를 채운다.
    /// 한 줄 안에서 뒤 글자의 윤곽이 앞 글자를 덮지 않게 두 번에 나눠 그린다.
    static func draw(_ pieces: [Piece], rim: NSColor, in ctx: CGContext) {
        guard !pieces.isEmpty else { return }
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(rim.cgColor)
        for piece in pieces {
            ctx.setLineWidth(piece.rimWidth)
            ctx.addPath(piece.path)
            ctx.strokePath()
        }
        for piece in pieces {
            ctx.setFillColor(piece.color.cgColor)
            ctx.addPath(piece.path)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// 선 하나를 윤곽과 함께 채운다(밑줄처럼). 선 바깥 `rim`만큼만 두른다.
    static func fill(rect: CGRect, color: NSColor, rim: NSColor, outset: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(rim.cgColor)
        ctx.fill(rect.insetBy(dx: -outset, dy: -outset))
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
    }
}
