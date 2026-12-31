import AppKit
import UsageBoxCore

/// 평소 박스의 치수.
enum CompactMetrics {
    static let height: CGFloat = 38
    static let cornerRadius: CGFloat = 11
    static let sidePadding: CGFloat = 4
    static let slotWidth: CGFloat = 68

    /// 켠 개수만큼의 한 줄 폭. 4칸이면 280이다.
    static func width(slots: Int) -> CGFloat { BoxGeometry.rowWidth(slots: slots) }
    /// n번째 칸의 시작점 x. 4, 72, 140, 208 …
    static func slotOrigin(_ index: Int) -> CGFloat { sidePadding + slotWidth * CGFloat(index) }

    /// 모두 껐을 때 «AI 켜기» 박스.
    static let emptyWidth: CGFloat = BoxGeometry.emptyWidth
    static let emptyFontSize: CGFloat = 14

    static let markSize: CGFloat = 26
    static let markY: CGFloat = 6
    static let markGap: CGFloat = 3
    static let mutedOpacity: CGFloat = 0.45

    static let valueY: CGFloat = 8
    static let valueLineHeight: CGFloat = 22
    static let valueMaxWidth: CGFloat = 39

    static let underlineY: CGFloat = 30
    static let underlineHeight: CGFloat = 2

    static let symbolBoxWidth: CGFloat = 28
    static let symbolBoxHeight: CGFloat = 22
    static let symbolSize: CGFloat = 18
    static let symbolLineWidth: CGFloat = 1.8
    /// 기호의 윤곽선. 전경보다 먼저 굵게 긋는다.
    static let symbolRimWidth: CGFloat = 3.8
    /// 그림자를 그릴 때 몸체를 그림 밖으로 내보내는 여유. 흐림 반경보다 넉넉히 둔다.
    static let shadowRunaway: CGFloat = 128

    /// 대체 마크: 26 안에 22×22, 반경 5.
    static let fallbackSize: CGFloat = 22
    static let fallbackRadius: CGFloat = 5

    /// 그림자가 잘리지 않게 창을 박스보다 이만큼 키운다.
    static let shadowMargin: CGFloat = 16

    /// 박스 크기에 그림자 여백을 더한 창 크기.
    static func panelSize(box: CGSize) -> CGSize {
        CGSize(width: box.width + shadowMargin * 2, height: box.height + shadowMargin * 2)
    }
}

/// 평소 박스의 색. 값은 모두 **BoxPalette 한곳**에서 받는다.
enum CompactColor {
    static var palette: BoxPalette { BoxPalette.current }

    /// 바탕은 밝기로 정한 색을 투명도만큼 비워 칠한다.
    static var background: NSColor { NSColor(palette.background.withAlpha(palette.fillAlpha)) }
    static var border: NSColor { NSColor(palette.compactBorder.withAlpha(palette.borderAlpha)) }
    static var shadow: NSColor { NSColor(BoxPalette.shadowColor.withAlpha(palette.shadowAlpha)) }
    /// 글자 윤곽.
    static var rim: NSColor { NSColor(palette.rim.withAlpha(palette.rimOpacity)) }
    static var normal: NSColor { NSColor(palette.ink) }
    static var warn: NSColor { NSColor(palette.warn) }
    static var limit: NSColor { NSColor(palette.limit) }
    static var muted: NSColor { NSColor(palette.mutedInk) }
    static var symbol: NSColor { NSColor(palette.symbol) }
    static var loading: NSColor { NSColor(palette.loading) }
    static var fallbackBackground: NSColor { NSColor(palette.markTile) }

    static func ink(for severity: UsageSeverity) -> NSColor {
        NSColor(palette.ink(for: severity))
    }
}

extension NSColor {
    /// 팔레트의 색을 AppKit 색으로.
    convenience init(_ c: BoxRGBA) {
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

/// 평소에 띄우는 박스. 값(BoxModel)만 받는다.
/// 켠 개수만큼 가로로 늘어나고, 화면을 넘을 때만 줄을 바꾼다.
final class CompactBoxView: NSView {

    var model: BoxModel {
        didSet {
            guard model != oldValue else { return }
            resizeToFit()
            needsDisplay = true
        }
    }

    /// 한 줄에 놓을 칸 수. 0이면 전부 한 줄에.
    var slotsPerRow: Int = 0 {
        didSet {
            guard slotsPerRow != oldValue else { return }
            resizeToFit()
            needsDisplay = true
        }
    }

    /// 마크를 일부러 대체 글자로 그린다(그림 저장의 «아이콘 없음» 장면 전용).
    var forceFallbackMarks = false {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }   // 좌상단 원점으로 그린다
    override var isOpaque: Bool { false }

    init(model: BoxModel, slotsPerRow: Int = 0) {
        self.model = model
        self.slotsPerRow = slotsPerRow
        super.init(frame: .zero)
        resizeToFit()
    }

    required init?(coder: NSCoder) { fatalError("쓰지 않음") }

    /// 한 줄에 실제로 놓는 칸 수.
    var slotsInRow: Int {
        let count = model.rows.count
        guard count > 0 else { return 0 }
        return slotsPerRow > 0 ? min(slotsPerRow, count) : count
    }

    /// 줄 수.
    var rowCount: Int {
        let per = slotsInRow
        guard per > 0 else { return 1 }
        return Int(ceil(Double(model.rows.count) / Double(per)))
    }

    /// 박스 자체의 크기(그림자 여백 제외).
    var boxSize: CGSize {
        guard !model.isEmpty else {
            return CGSize(width: CompactMetrics.emptyWidth, height: CompactMetrics.height)
        }
        return CGSize(
            width: CompactMetrics.width(slots: slotsInRow),
            height: CompactMetrics.height * CGFloat(rowCount)
        )
    }

    /// 창(뷰) 크기. 그림자가 잘리지 않게 사방 여백을 둔다.
    var panelSize: CGSize { CompactMetrics.panelSize(box: boxSize) }

    /// 박스(그림자 여백을 뺀 부분)의 네모.
    var boxRect: CGRect {
        CGRect(origin: CGPoint(x: CompactMetrics.shadowMargin, y: CompactMetrics.shadowMargin),
               size: boxSize)
    }

    /// 내용에 맞춰 뷰 크기를 맞춘다.
    func resizeToFit() {
        let want = panelSize
        if frame.size != want { setFrameSize(want) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let box = boxRect
        let path = NSBezierPath(
            roundedRect: box,
            xRadius: CompactMetrics.cornerRadius,
            yRadius: CompactMetrics.cornerRadius
        )

        // 1) 그림자. 바깥에만 남긴다. 안으로 비쳐 배경이 더 어두워지지 않게
        //    둥근 사각형 **밖**으로 오려 낸 다음 그린다.
        //
        //    오려 내기만 하면 곡선의 반투명 화소에서 **몸체**가 샌다. 가장자리
        //    덮개가 0.5인 화소는 오려 내기 0.5 × 채우기 0.5 = 0.25만큼 불투명
        //    검정이 남아, 95% 투명에서도 네 모서리에만 검은 점선처럼 보였다.
        //    그래서 몸체를 그림 밖(왼쪽)에 두고 그림자만 오프셋으로 제자리에
        //    떨어뜨린다. 몸체는 한 화소도 남지 않는다.
        //    가로로 옮기는 것은 뒤집힌 뷰에서도 x의 방향이 그대로이기 때문이다.
        let away = bounds.width + CompactMetrics.shadowRunaway
        ctx.saveGState()
        ctx.addRect(bounds)
        ctx.addPath(path.cgPath)
        ctx.clip(using: .evenOdd)
        let shadow = NSShadow()
        shadow.shadowColor = CompactColor.shadow
        shadow.shadowBlurRadius = 8
        // 뒤집힌 뷰에서는 아래로 가는 그림자의 y가 음수다.
        // 몸체를 away만큼 왼쪽으로 보냈으니 그림자는 그만큼 오른쪽으로 되돌린다.
        shadow.shadowOffset = NSSize(width: away, height: -3)
        shadow.set()
        NSColor.black.setFill()
        NSBezierPath(
            roundedRect: box.offsetBy(dx: -away, dy: 0),
            xRadius: CompactMetrics.cornerRadius,
            yRadius: CompactMetrics.cornerRadius
        ).fill()
        ctx.restoreGState()

        // 2) 둥근 모서리 밖의 빈 부분. 잡아 끌 수 있게 1%만 깐다.
        ctx.saveGState()
        ctx.addRect(box)
        ctx.addPath(path.cgPath)
        ctx.clip(using: .evenOdd)
        NSColor(CompactColor.palette.background.withAlpha(0.01)).setFill()
        ctx.fill(box)
        ctx.restoreGState()

        // 3) 바탕 한 장.
        CompactColor.background.setFill()
        path.fill()

        // 4) 안쪽 테두리 1.
        let border = NSBezierPath(
            roundedRect: box.insetBy(dx: 0.5, dy: 0.5),
            xRadius: CompactMetrics.cornerRadius - 0.5,
            yRadius: CompactMetrics.cornerRadius - 0.5
        )
        border.lineWidth = 1
        CompactColor.border.setStroke()
        border.stroke()

        guard !model.isEmpty else {
            drawEmptyLabel(in: box)
            return
        }

        let per = max(1, slotsInRow)
        for (index, row) in model.rows.enumerated() {
            let col = index % per
            let line = index / per
            drawSlot(
                row: row,
                slotX: box.minX + CompactMetrics.slotOrigin(col),
                slotY: box.minY + CompactMetrics.height * CGFloat(line)
            )
        }
    }

    /// 모두 껐을 때: 가운데에 «AI 켜기»만. 숫자와 같은 윤곽을 두른다.
    private func drawEmptyLabel(in box: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let font = NSFont.systemFont(ofSize: CompactMetrics.emptyFontSize, weight: .bold)
        let text = NSAttributedString(string: "AI 켜기", attributes: [
            .font: font,
            .foregroundColor: CompactColor.normal,
            GlyphOutline.widthKey: GlyphOutline.numberWidth,
        ])
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let origin = CGPoint(
            x: (box.midX - width / 2).rounded(),
            y: (box.midY + (ascent - descent) / 2).rounded()
        )
        GlyphOutline.draw(GlyphOutline.pieces(of: line, at: origin),
                          rim: CompactColor.rim, in: ctx)
    }

    // MARK: - 칸 하나

    private func drawSlot(row: ItemRow, slotX: CGFloat, slotY: CGFloat) {
        let state = CompactRule.state(for: row)
        let mark = forceFallbackMarks ? nil : ProviderMark.appIcon(for: row.item)

        // 마크 + 간격 3 + (값 또는 기호). 묶음을 칸 가운데에 맞춘다.
        let tail: CGFloat
        var line: CTLine?
        var lineWidth: CGFloat = 0
        var lineScale: CGFloat = 1
        var capHeight: CGFloat = 0
        var opacity: CGFloat = 1
        var ink = CompactColor.normal

        switch state {
        case .value(let choice), .lastValue(let choice):
            if case .lastValue = state {
                opacity = CompactMetrics.mutedOpacity
                ink = CompactColor.muted
            } else {
                ink = CompactColor.ink(for: choice.severity)
            }
            let value = CompactValueText.make(percent: choice.displayPercent, color: ink)
            capHeight = value.capHeight
            let made = CTLineCreateWithAttributedString(value.text)
            line = made
            lineWidth = CGFloat(CTLineGetTypographicBounds(made, nil, nil, nil))
            // 값 폭 상한 39. 넘으면 값 전체를 39에 맞춰 균일 축소한다.
            if lineWidth > CompactMetrics.valueMaxWidth {
                lineScale = CompactMetrics.valueMaxWidth / lineWidth
                lineWidth = CompactMetrics.valueMaxWidth
            }
            tail = lineWidth
        case .symbol:
            tail = CompactMetrics.symbolBoxWidth
        }

        let groupWidth = CompactMetrics.markSize + CompactMetrics.markGap + tail
        // 그리기 직전에 원점을 정수 픽셀로 반올림한다.
        let groupX = (slotX + ((CompactMetrics.slotWidth - groupWidth) / 2).rounded())

        let markBox = CGRect(
            x: groupX, y: slotY + CompactMetrics.markY,
            width: CompactMetrics.markSize, height: CompactMetrics.markSize
        )
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.saveGState()
        ctx?.setAlpha(opacity)
        ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
        if let mark {
            // 뒤집힌 뷰(isFlipped = true)에서는 respectFlipped를 켜야 아이콘이 똑바로 그려진다.
            // 4인자 draw는 respectFlipped: false와 같아서 위아래가 뒤집힌다.
            mark.draw(in: markBox, from: .zero, operation: .sourceOver, fraction: 1,
                      respectFlipped: true, hints: nil)
        } else {
            drawFallbackMark(row.item, in: markBox)
        }
        ctx?.endTransparencyLayer()
        ctx?.restoreGState()

        let tailX = groupX + CompactMetrics.markSize + CompactMetrics.markGap

        switch state {
        case .value(let choice), .lastValue(let choice):
            guard let line else { break }
            drawValue(line: line, capHeight: capHeight, x: tailX, slotY: slotY, scale: lineScale)
            if choice.underlined, let ctx = NSGraphicsContext.current?.cgContext {
                // 선 바깥 1만 윤곽색으로 두른다.
                GlyphOutline.fill(
                    rect: CGRect(x: tailX, y: slotY + CompactMetrics.underlineY,
                                 width: lineWidth, height: CompactMetrics.underlineHeight),
                    color: ink,
                    rim: CompactColor.rim, outset: 1, in: ctx
                )
            }
        case .symbol(let symbol):
            StatusGlyph.draw(
                symbol,
                in: CGRect(x: tailX, y: slotY + (CompactMetrics.height - CompactMetrics.symbolBoxHeight) / 2,
                           width: CompactMetrics.symbolBoxWidth, height: CompactMetrics.symbolBoxHeight)
            )
        }
    }

    /// 마크가 없을 때: 26 안에 22×22, 반경 5, 배경 #405164, 가운데 흰색 한 글자 14 굵게.
    private func drawFallbackMark(_ item: UsageItem, in markBox: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inset = (CompactMetrics.markSize - CompactMetrics.fallbackSize) / 2
        let box = markBox.insetBy(dx: inset, dy: inset)

        CompactColor.fallbackBackground.setFill()
        NSBezierPath(
            roundedRect: box,
            xRadius: CompactMetrics.fallbackRadius,
            yRadius: CompactMetrics.fallbackRadius
        ).fill()

        let text = NSAttributedString(
            string: item.letter,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .bold),
                .foregroundColor: NSColor.white,
            ]
        )
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)   // 뒤집힌 뷰 보정
        ctx.textPosition = CGPoint(
            x: (box.midX - width / 2).rounded(),
            y: (box.midY + (ascent - descent) / 2).rounded()
        )
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawValue(line: CTLine, capHeight: CGFloat, x: CGFloat, slotY: CGFloat, scale: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // 높이 22짜리 한 줄 상자 가운데에 숫자 높이를 맞춘다.
        let baseline = (slotY + CompactMetrics.valueY + CompactMetrics.valueLineHeight / 2 + capHeight / 2).rounded(.down)

        ctx.saveGState()
        if scale != 1 {
            let centerY = slotY + CompactMetrics.valueY + CompactMetrics.valueLineHeight / 2
            ctx.translateBy(x: x, y: centerY)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -x, y: -centerY)
        }
        // 숫자 뒤에 면을 깔지 않는다. 글리프 경로에 윤곽을 먼저 긋고 그 위를 채운다.
        GlyphOutline.draw(GlyphOutline.pieces(of: line, at: CGPoint(x: x, y: baseline)),
                          rim: CompactColor.rim, in: ctx)
        ctx.restoreGState()
    }
}

struct CompactValue {
    var text: NSAttributedString
    /// 숫자 글꼴의 대문자 높이. 세로 가운데를 맞출 때 쓴다.
    var capHeight: CGFloat
}

enum CompactValueText {
    /// 숫자 16 굵게, % 12 굵게(가늘면 투명한 바탕에서 흐려 보인다), 앞 간격 1, 기준선 일치.
    /// 100%만 숫자 13, % 11, 자간 −0.4.
    static func make(percent: Int, color: NSColor) -> CompactValue {
        let isHundred = percent == 100
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: isHundred ? 13 : 16, weight: .bold)
        let percentFont = NSFont.monospacedDigitSystemFont(ofSize: isHundred ? 11 : 12, weight: .bold)

        let text = NSMutableAttributedString()
        let number = NSMutableAttributedString(
            string: "\(percent)",
            attributes: [
                .font: numberFont, .foregroundColor: color,
                GlyphOutline.widthKey: GlyphOutline.numberWidth,
            ]
        )
        // «앞 간격 1»: 숫자 마지막 글자 뒤를 1만큼 띄운다.
        number.addAttribute(.kern, value: 1.0, range: NSRange(location: number.length - 1, length: 1))
        text.append(number)
        text.append(NSAttributedString(string: "%", attributes: [
            .font: percentFont, .foregroundColor: color,
            GlyphOutline.widthKey: GlyphOutline.percentWidth,
        ]))

        if isHundred {
            text.addAttribute(.tracking, value: -0.4, range: NSRange(location: 0, length: text.length))
        }
        return CompactValue(text: text, capHeight: numberFont.capHeight)
    }
}
