import AppKit
import UsageBoxCore

/// 평소 칸의 마크. 설치된 앱의 아이콘을 원래 색과 투명도 그대로 쓴다.
/// 앱을 실행하지 않고 아이콘만 읽는다.
///
/// 앱 아이콘(.icns)은 16부터 1024@2x까지 여러 크기를 품고 있다.
/// `tiffRepresentation`은 **그 전부를 비트맵으로 풀어** NSImage에 붙여 두기 때문에
/// 아이콘 하나에 180MB씩 잡아먹었다. 그래서 여기서는
///  - 쓸 작은 크기(26pt의 배율 1·2)로 **한 번만 그려 그것만 보관하고**,
///  - 일반 아이콘인지도 32px짜리 작은 그림끼리 비교한다.
enum ProviderMark {

    /// 평소 칸에 그릴 크기(pt). CompactMetrics.markSize와 같다.
    private static let markSide: CGFloat = 26
    /// 화면 배율 1·2 두 벌만 만든다.
    private static let scales: [CGFloat] = [1, 2]
    /// 일반 아이콘 판별용 크기(px). 가려낼 수 있을 만큼만 작게.
    private static let probeSide = 32

    /// 만들어 둔 작은 마크. 앱 경로로 기억한다. 없는 경우(nil)도 기억해 두 번 읽지 않는다.
    private static var cache: [String: NSImage?] = [:]

    /// 항목의 마크. 앱 경로가 없거나(안티그래비티·직접 추가) 앱이 없거나
    /// 일반 문서 아이콘·빈 그림이면 nil이고, 그릴 쪽에서 대체 글자를 그린다.
    static func appIcon(for item: UsageItem) -> NSImage? {
        guard let path = item.appPath, !path.isEmpty else { return nil }
        if let cached = cache[path] { return cached }
        let made = make(path: path)
        cache[path] = made
        return made
    }

    static func clearCache() { cache.removeAll() }

    /// 메뉴 행에 쓸 작은 마크. 아이콘이 없으면 글자 타일을 그려 준다(그림 21, 글자 타일 19).
    static func menuIcon(for item: UsageItem) -> NSImage? {
        if let icon = appIcon(for: item) {
            let copy = icon.copy() as? NSImage ?? icon
            copy.size = NSSize(width: menuSide, height: menuSide)
            return copy
        }
        return letterTile(item.letter)
    }

    private static let menuSide: CGFloat = 18

    /// 글자 하나를 둥근 타일로 그린다. 박스의 대체 마크와 같은 꼴이다.
    private static func letterTile(_ letter: String) -> NSImage? {
        guard !letter.isEmpty else { return nil }
        let side = menuSide
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        defer { image.unlockFocus() }

        NSColor(srgbRed: 0x40 / 255, green: 0x51 / 255, blue: 0x64 / 255, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side),
                     xRadius: 4, yRadius: 4).fill()

        let text = NSAttributedString(string: letter, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        return image
    }

    // MARK: - 만들기

    private static func make(path: String) -> NSImage? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let source = NSWorkspace.shared.icon(forFile: path)
        guard source.size.width > 0, !source.representations.isEmpty else { return nil }
        // 일반 문서 아이콘이 돌아오면 쓰지 않는다. 작은 그림끼리 비교해 큰 판을 풀지 않는다.
        if let generic = genericProbe, let mine = probe(source), mine == generic { return nil }
        return small(source)
    }

    /// 쓸 크기로만 그려 그것만 보관한다. 원본 NSImage는 여기서 놓아 준다.
    private static func small(_ source: NSImage) -> NSImage? {
        let out = NSImage(size: NSSize(width: markSide, height: markSide))
        var made = false
        for scale in scales {
            let px = Int((markSide * scale).rounded())
            guard let rep = bitmap(source, pixels: px) else { continue }
            // 픽셀 수는 그대로 두고 pt 크기를 못 박아 이 그림의 배율을 정한다.
            rep.size = NSSize(width: markSide, height: markSide)
            out.addRepresentation(rep)
            made = true
        }
        guard made else { return nil }
        out.isTemplate = false
        return out
    }

    /// 원본을 px×px 비트맵에 그린다. 작은 자리에 그리므로 큰 표현은 풀리지 않는다.
    private static func bitmap(_ source: NSImage, pixels: Int) -> NSBitmapImageRep? {
        guard pixels > 0, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)   // 그리는 동안은 1pt = 1px
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
            from: .zero, operation: .copy, fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// 일반 아이콘 판별용 작은 지문.
    private static func probe(_ source: NSImage) -> Data? {
        bitmap(source, pixels: probeSide)?.representation(using: .png, properties: [:])
    }

    /// 없는 경로에 대해 돌려주는 일반 아이콘의 지문. 한 번만 읽는다.
    private static let genericProbe: Data? = {
        let missing = "/\(UUID().uuidString)/\(UUID().uuidString).noapp"
        return probe(NSWorkspace.shared.icon(forFile: missing))
    }()
}
