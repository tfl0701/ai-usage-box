import AppKit
import SwiftUI
import UsageBoxCore

/// «배경 조절» 창의 치수.
enum BackgroundMetrics {
    static let width: CGFloat = 416
    static let cornerRadius: CGFloat = 14

    static let titleHeight: CGFloat = 46
    static let titleFontSize: CGFloat = 15

    static let bodySidePadding: CGFloat = 24
    static let bodyVerticalPadding: CGFloat = 18
    /// 항목 사이.
    static let itemGap: CGFloat = 16

    static let sliderWidth: CGFloat = 368
    static let sliderHeight: CGFloat = 24
    static let captionFontSize: CGFloat = 13
    static let hintFontSize: CGFloat = 13
    static let hintLineHeight: CGFloat = 20

    static let buttonRowSidePadding: CGFloat = 24
    static let buttonRowVerticalPadding: CGFloat = 14
    static let buttonHeight: CGFloat = 30
    static let buttonRadius: CGFloat = 7

    static let bodyFontSize: CGFloat = 14
}

/// 조절 창과 메뉴 색은 고정한다(배경 조절을 따라가지 않는다).
enum BackgroundColor {
    static let surface = Color(hex: 0xFAFBFD)
    static let ink = Color(hex: 0x1C293C)
    static let value = Color(hex: 0x145BB8)
    static let caption = Color(hex: 0x526278)
    static let hint = Color(hex: 0x465A71)
    static let rule = Color(hex: 0xDCE3EC)
    static let primary = Color(hex: 0x1265D9)
}

/// 조절 창이 들고 있는 상태.
@MainActor
final class BackgroundModel: ObservableObject {
    /// 저장된 값. «투명도 줄이기»가 켜져도 이 값은 그대로다.
    @Published var settings: BackgroundSettings
    /// 시스템 «투명도 줄이기».
    @Published var reduceTransparency: Bool

    /// 값이 바뀔 때마다 부른다(끌기 중에도 단계마다).
    var onChange: ((BackgroundSettings) -> Void)?

    init(settings: BackgroundSettings, reduceTransparency: Bool) {
        self.settings = settings
        self.reduceTransparency = reduceTransparency
    }

    /// 실제로 쓰는 투명도.
    var effectiveTransparency: Int {
        BackgroundMath.effectiveTransparency(
            saved: settings.transparency, reduceTransparency: reduceTransparency
        )
    }

    /// 투명도 줄에 보일 글. 잠겼으면 저장값을 함께 읽는다.
    var transparencyReadout: String {
        reduceTransparency
            ? "0% (저장값 \(settings.transparency)%)"
            : "\(settings.transparency)%"
    }

    var brightnessReadout: String { "\(settings.brightness)%" }

    var hint: String {
        reduceTransparency
            ? "“투명도 줄이기”가 켜져 있어 배경을 불투명하게 표시합니다."
            : "흰 화면에서는 밝기를 높이고, 검은 화면에서는 낮춰 보세요."
    }

    func setTransparency(_ v: Int) {
        let snapped = snap(v, in: BackgroundSettings.transparencyRange)
        guard snapped != settings.transparency else { return }
        settings.transparency = snapped
        onChange?(settings)
    }

    func setBrightness(_ v: Int) {
        let snapped = snap(v, in: BackgroundSettings.brightnessRange)
        guard snapped != settings.brightness else { return }
        settings.brightness = snapped
        onChange?(settings)
    }

    /// «기본값으로»: 두 값만 한 번에 되돌린다. 잠긴 상태에서도 저장값은 80%가 된다.
    func restoreDefaults() {
        guard settings != .default else { return }
        settings = .default
        onChange?(settings)
    }

    private func snap(_ v: Int, in range: ClosedRange<Int>) -> Int {
        let step = BackgroundSettings.step
        let rounded = (Double(v) / Double(step)).rounded() * Double(step)
        return min(max(Int(rounded), range.lowerBound), range.upperBound)
    }
}

/// 조절 창. 박스와 겹치지 않게 열고, 이미 열려 있으면 앞으로 가져온다.
@MainActor
final class BackgroundWindowController: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private let model: BackgroundModel

    var isOpen: Bool { window != nil }

    init(model: BackgroundModel) {
        self.model = model
        super.init()
    }

    /// `avoid`는 박스가 차지한 화면 네모(화면 좌표)다.
    func show(avoiding avoid: CGRect?, on screen: NSScreen?) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let host = NSHostingView(rootView: BackgroundView(model: model, onDone: { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        }))
        host.frame = CGRect(x: 0, y: 0, width: BackgroundMetrics.width, height: 10)
        let height = host.fittingSize.height

        let panel = EscapablePanel(
            contentRect: CGRect(x: 0, y: 0, width: BackgroundMetrics.width, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        // Esc도 «완료»와 같다: 지금 값을 유지하고 닫는다.
        panel.onCancel = { [weak self] in MainActor.assumeIsolated { self?.close() } }
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.title = "배경 조절"
        panel.contentView = host
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating

        place(panel, avoiding: avoid, on: screen)
        window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 완료·닫기·이스케이프 모두 현재 값을 유지하고 닫는다.
    func close() {
        window?.close()
        window = nil
    }

    func windowWillClose(_ notification: Notification) { window = nil }

    /// 박스와 겹치지 않게 놓는다. 아래가 좁으면 위로, 그래도 좁으면 화면 가운데.
    private func place(_ panel: NSPanel, avoiding avoid: CGRect?, on screen: NSScreen?) {
        let area = (screen ?? NSScreen.main)?.visibleFrame ?? panel.frame
        let size = panel.frame.size
        let gap: CGFloat = 12

        guard let avoid, area.intersects(avoid) else {
            panel.center()
            return
        }

        var origin = CGPoint(
            x: min(max(avoid.midX - size.width / 2, area.minX), area.maxX - size.width),
            y: avoid.minY - gap - size.height
        )
        if origin.y < area.minY {
            origin.y = avoid.maxY + gap               // 아래가 좁으면 위로
        }
        if origin.y + size.height > area.maxY {
            origin.y = max(area.minY, area.midY - size.height / 2)
        }
        panel.setFrameOrigin(origin)
    }
}
