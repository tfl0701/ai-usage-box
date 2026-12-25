import AppKit
import SwiftUI
import UsageBoxCore

/// 키보드 초점을 절대 가져가지 않는 창.
final class BoxPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 평소 박스의 마우스 처리. 그리기는 CompactBoxView가 한다.
final class BoxEventView: NSView {

    /// 그림자 여백을 뺀 실제 박스 자리. 이 밖의 누르기는 아래 창으로 지나간다.
    ///
    /// 칸 수가 바뀌면 여기가 바뀐다. frame을 고친 **뒤**에 대입하므로, AppKit이
    /// frame 변경 때 부른 updateTrackingAreas는 아직 옛 네모를 썼다.
    /// 그래서 여기서 다시 잡아 준다. 안 그러면 새 칸에서 마우스 올림이 안 먹는다.
    var boxRect: CGRect = .zero {
        didSet {
            guard boxRect != oldValue else { return }
            updateTrackingAreas()
            window?.invalidateCursorRects(for: self)
        }
    }

    var onHoverChanged: ((Bool) -> Void)?
    var onMouseDown: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?
    /// 접근성이 읽어 주는 이름.
    var accessibilityTitle: String = "사용량 박스"
    /// 끌지 않은 기본 클릭. 모두 껐을 때 «AI 켜기»가 메뉴를 여는 데 쓴다.
    var onPrimaryClick: ((NSEvent) -> Void)?
    /// 끌기 중에도 창 원점을 작업 영역 안에 가둔다.
    var clampWindowOrigin: ((CGPoint) -> CGPoint)?

    /// 박스 위에서 받은 휠 입력. 상세가 스크롤될 때만 쓴다.
    var onScroll: ((CGFloat) -> Void)?

    private var tracking: NSTrackingArea?
    private var dragging = false
    private var startMouse: CGPoint = .zero
    private var startOrigin: CGPoint = .zero

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        return boxRect.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: boxRect,
            options: [.mouseEnteredAndExited, .activeAlways, .cursorUpdate],
            owner: self
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(boxRect, cursor: dragging ? .closedHand : .openHand)
    }

    override func cursorUpdate(with event: NSEvent) {
        (dragging ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    override func mouseEntered(with event: NSEvent) { onHoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { onHoverChanged?(false) }

    override func mouseDown(with event: NSEvent) {
        // Control+클릭은 맥에서 오른쪽 클릭과 같다. AppKit이 알아서 바꿔 주지 않으므로
        // 여기서 같은 메뉴를 연다(트랙패드 한 손가락 사용자를 위해).
        if event.modifierFlags.contains(.control), let menu {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        onMouseDown?()
        startMouse = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - startMouse.x
        let dy = now.y - startMouse.y
        if !dragging {
            guard hypot(dx, dy) >= HoverTiming.dragThreshold else { return }
            dragging = true
            window?.invalidateCursorRects(for: self)
            NSCursor.closedHand.set()
            onDragBegan?()
        }
        var origin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        if let clampWindowOrigin { origin = clampWindowOrigin(origin) }
        window?.setFrameOrigin(origin)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            window?.invalidateCursorRects(for: self)
            NSCursor.openHand.set()
            onDragEnded?()
        } else {
            // 움직이지 않은 누르기. 평소에는 아무 일도 없고, 모두 껐을 때만 메뉴를 연다.
            onPrimaryClick?(event)
        }
        // 손을 뗀 뒤 포인터가 안에 있으면 머무름을 다시 센다.
        if let window, boxRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            onHoverChanged?(true)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.scrollingDeltaY)
    }

    // MARK: - 접근성

    /// 모두 껐을 때 «AI 켜기»는 눌러야 메뉴가 열린다. 마우스 없이도 열 수 있게
    /// 접근성에 누를 수 있는 단추로 알리고, 누름 동작으로 같은 메뉴를 연다.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { accessibilityTitle }
    override func accessibilityPerformPress() -> Bool {
        guard let menu else { return false }
        // 마우스 자리가 아니라 박스 왼쪽 아래에 연다.
        menu.popUp(positioning: nil,
                   at: NSPoint(x: boxRect.minX, y: boxRect.maxY),
                   in: self)
        return true
    }
}

/// 메뉴가 열리고 닫히는 것을 **한곳에서** 받는다.
///
/// 오른쪽 누르기, Control+누르기, «AI 켜기» 누르기, 접근성 누름 — 어느 길로 열어도
/// AppKit은 **메뉴 대리자**의 이 함수들을 부른다. 뷰의 `willOpenMenu`는 오른쪽 누르기
/// 한 길에만 오므로, 나머지 길에서는 «메뉴가 열렸다»를 놓쳐 메뉴 위로 상세가 떴다.
@MainActor
final class MenuWatcher: NSObject, NSMenuDelegate {
    var onNeedsUpdate: ((NSMenu) -> Void)?
    var onWillOpen: (() -> Void)?
    var onDidClose: (() -> Void)?

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.supermenu == nil else { return }   // 하위 메뉴는 그대로
        onNeedsUpdate?(menu)
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu.supermenu == nil else { return }
        onWillOpen?()
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu.supermenu == nil else { return }
        onDidClose?()
    }
}

/// 평소 박스 창과, 마우스를 올렸을 때 뜨는 자식 상세 패널을 함께 다룬다.
@MainActor
final class BoxWindowController {

    private let panel: BoxPanel
    private let eventView: BoxEventView
    private let compactView: CompactBoxView

    private let detailPanel: BoxPanel
    private let detailHost: NSHostingView<DetailBoxView>

    private let defaults: UserDefaults
    private var model: BoxModel

    private var dwellTimer: Timer?
    private var hovering = false
    /// 끄는 동안 쓰는 화면. 잠깐 어느 화면과도 안 겹쳐도 다른 모니터로 튀지 않게 붙잡아 둔다.
    private var stickyScreen: NSScreen?
    private var detailShown = false
    /// 상세에 걸어 둔 높이 제한. 없으면 nil.
    private var detailLimit: CGFloat?
    /// 제한이 걸린 상세를 위로 밀어 올린 양.
    private var detailScroll: CGFloat = 0
    /// 다시 그리기 번호(DetailBoxView.drawing).
    private var drawing = 0
    /// 화면 구성 변경과 시간대 변경 알림의 토큰. 창이 사라질 때 해제한다.
    private(set) var screenObserver: NSObjectProtocol?
    private(set) var timeZoneObserver: NSObjectProtocol?
    /// 메뉴가 열려 있는 동안 참. 그동안은 상세를 띄우지 않는다.
    private(set) var menuOpen = false
    /// 메뉴 열고 닫힘을 받는 한곳.
    private let menuWatcher = MenuWatcher()

    /// 메뉴를 열 때마다 다시 짜라고 알린다(AppDelegate가 채운다).
    var onMenuNeedsUpdate: ((NSMenu) -> Void)?

    /// 오른쪽 누르기 메뉴. 메뉴를 열면 상세를 닫는다.
    var menu: NSMenu? {
        didSet {
            eventView.menu = menu
            // 어느 길로 열든 한곳에서 받는다.
            menu?.delegate = menuWatcher
        }
    }

    /// 모두 껐을 때는 기본 클릭으로도 같은 메뉴를 연다.
    private var showsEmptyBox: Bool { model.isEmpty }

    /// - Parameter presentOnScreen: 거짓이면 창을 화면에 올리지 않는다.
    ///   회귀 시험이 자리와 크기를 재려고 쓴다(시험하는 동안 화면에 아무것도 뜨지 않게).
    init(model: BoxModel, defaults: UserDefaults = .standard, presentOnScreen: Bool = true) {
        self.model = model
        self.defaults = defaults

        compactView = CompactBoxView(model: model)
        let frame = CGRect(origin: .zero, size: compactView.panelSize)

        eventView = BoxEventView(frame: frame)
        eventView.boxRect = compactView.boxRect
        eventView.accessibilityTitle = model.isEmpty
            ? "AI 켜기. 눌러서 메뉴 열기" : "사용량 박스. 눌러서 메뉴 열기"
        compactView.frame = frame
        compactView.autoresizingMask = [.width, .height]
        eventView.addSubview(compactView)

        panel = BoxPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = eventView
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false          // 시스템 그림자 끔. 박스가 직접 그린다.
        // 배경 투명도는 그리기에서만 정한다. 창 자체는 늘 불투명도 1이고 입력을 받는다.
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false

        detailHost = NSHostingView(rootView: DetailBoxView(model: model))
        let detailSize = BoxMetrics.panelSize(for: model)
        detailHost.frame = CGRect(origin: .zero, size: detailSize)
        detailPanel = BoxPanel(
            contentRect: detailHost.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        detailPanel.contentView = detailHost
        detailPanel.isOpaque = false
        detailPanel.backgroundColor = .clear
        detailPanel.hasShadow = false
        detailPanel.ignoresMouseEvents = true      // 초점도 마우스도 받지 않는다
        detailPanel.hidesOnDeactivate = false
        detailPanel.collectionBehavior = panel.collectionBehavior
        detailPanel.isReleasedWhenClosed = false
        detailPanel.alphaValue = 0

        wireMenuWatcher()
        wireEvents()
        placePanelAtStart()
        applyAlwaysOnTop(Settings.alwaysOnTop(defaults))

        if presentOnScreen {
            panel.addChildWindow(detailPanel, ordered: .above)
            panel.orderFrontRegardless()
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapIntoWorkArea() }
        }
        // 앱이 켜진 채 맥의 시간대가 바뀌면 같은 값도 다른 시각으로 적어야 한다.
        timeZoneObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            NSTimeZone.resetSystemTimeZone()   // 기억해 둔 옛 시간대를 버린다
            MainActor.assumeIsolated { self?.redraw() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let timeZoneObserver { NotificationCenter.default.removeObserver(timeZoneObserver) }
    }

    // MARK: - 값 갱신

    func update(model: BoxModel) {
        guard model != self.model else { return }
        // **바꾸기 전에** 지금 크기와 자리를 잡아 둔다. 뷰를 먼저 고치면
        // compactBoxFrame이 새 크기로 계산돼, 줄 수가 바뀔 때 박스가 한 줄 높이만큼
        // 튀어 오른다(38pt). 화면 판단도 옛 네모로 해야 한다.
        let oldSize = compactBoxSize
        let oldTopLeft = compactTopLeft
        let oldFrame = compactBoxFrame
        self.model = model
        compactView.slotsPerRow = slotsPerRowForScreen(count: model.rows.count)
        compactView.model = model
        eventView.accessibilityTitle = accessibilityTitle(for: model)
        applyCompactSize(from: oldSize, topLeft: oldTopLeft, boxFrame: oldFrame)
        detailLimit = nil
        detailScroll = 0
        detailHost.rootView = DetailBoxView(model: model, drawing: drawing)
        detailHost.frame = CGRect(origin: .zero, size: BoxMetrics.panelSize(for: model))
        detailPanel.setContentSize(detailHost.frame.size)
        if detailShown { placeDetail() }
    }

    /// 모델은 같은데 배경 조절 값이나 시간대가 바뀌었을 때.
    /// 박스와 열린 상세를 같은 프레임에 다시 그린다.
    func redraw() {
        drawing += 1
        compactView.needsDisplay = true
        // 상세는 SwiftUI라 뿌리를 갈아 끼워야 다시 그린다.
        detailHost.rootView = DetailBoxView(model: model, maxHeight: detailLimit,
                                            scrollOffset: detailScroll, drawing: drawing)
        detailHost.needsDisplay = true
    }

    /// 배경 조절 창을 띄울 때 피할 자리.
    var boxScreenFrame: CGRect { compactBoxFrame }

    /// 창 자체의 네모(그림자 여백 포함). 회귀 시험이 창과 그림이 따로 노는지 본다.
    var panelFrame: CGRect { panel.frame }

    /// 누르기·마우스 올림을 받는 네모(창 안쪽 좌표).
    var hitRect: CGRect { eventView.boxRect }

    /// 상세의 뷰. 회귀 시험이 창을 띄우지 않고 그려 본다.
    var detailView: NSView { detailHost }

    /// 추적 영역이 지금 잡고 있는 네모들.
    var trackingRects: [CGRect] { eventView.trackingAreas.map(\.rect) }

    /// 박스가 놓인 화면.
    var currentScreen: NSScreen? {
        stickyScreen ?? BoxPlacement.bestScreen(for: compactBoxFrame) ?? NSScreen.main
    }

    // MARK: - 자리

    /// 지금 박스의 크기.
    private var compactBoxSize: CGSize { compactView.boxSize }

    /// 박스(그림자 뺀) 네모를 AppKit 좌표로.
    private var compactBoxFrame: CGRect {
        CGRect(
            origin: CGPoint(
                x: panel.frame.minX + CompactMetrics.shadowMargin,
                y: panel.frame.minY + CompactMetrics.shadowMargin
            ),
            size: compactBoxSize
        )
    }

    /// 작업 영역 폭에 맞춰 한 줄에 놓을 칸 수. 넘칠 때만 줄을 바꾼다.
    private func slotsPerRowForScreen(count: Int) -> Int {
        let width = workArea().size.width
        return BoxGeometry.compactLayout(count: count, workAreaWidth: width).perRow
    }

    /// 칸 수가 바뀌어 크기가 변했으면 창을 다시 재고,
    /// 가까운 좌우 가장자리까지의 거리와 위쪽 위치를 지켜 옮긴다. 저장한 자리는 건드리지 않는다.
    private func applyCompactSize(from oldSize: CGSize, topLeft oldTopLeft: CGPoint, boxFrame oldFrame: CGRect) {
        let newSize = compactBoxSize
        guard newSize != oldSize else { return }
        resizePanelToContent()
        let moved = BoxPlacement.resized(
            topLeft: oldTopLeft, from: oldSize, to: newSize,
            on: BoxPlacement.bestScreen(for: oldFrame)
        )
        panel.setFrameOrigin(panelOrigin(forBoxTopLeft: moved))
    }

    /// 지금 칸 수에 맞게 창·이벤트 뷰·그림 뷰를 같은 크기로 맞춘다.
    private func resizePanelToContent() {
        let want = compactView.panelSize
        guard eventView.frame.size != want else {
            // 크기가 같아도 박스 네모는 달라질 수 있다(줄 수만 바뀐 경우).
            eventView.boxRect = compactView.boxRect
            return
        }
        eventView.frame = CGRect(origin: .zero, size: want)
        compactView.frame = CGRect(origin: .zero, size: want)
        eventView.boxRect = compactView.boxRect
        panel.setContentSize(want)
    }

    /// 접근성이 읽어 줄 이름. 모두 껐을 때는 눌러서 할 일을 알린다.
    private func accessibilityTitle(for model: BoxModel) -> String {
        model.isEmpty ? "AI 켜기. 눌러서 메뉴 열기" : "사용량 박스. 눌러서 메뉴 열기"
    }

    private var compactTopLeft: CGPoint {
        CGPoint(x: compactBoxFrame.minX, y: compactBoxFrame.maxY)
    }

    private func panelOrigin(forBoxTopLeft topLeft: CGPoint) -> CGPoint {
        CGPoint(
            x: topLeft.x - CompactMetrics.shadowMargin,
            y: topLeft.y - compactBoxSize.height - CompactMetrics.shadowMargin
        )
    }

    private func placePanelAtStart() {
        compactView.slotsPerRow = slotsPerRowForScreen(count: model.rows.count)
        resizePanelToContent()
        let topLeft = BoxPlacement.startingTopLeft(defaults: defaults, size: compactBoxSize)
        panel.setFrameOrigin(panelOrigin(forBoxTopLeft: topLeft))
    }

    /// 모니터 배치가 바뀌면 화면 안으로 **보정만** 한다.
    /// 저장한 자리는 덮어쓰지 않는다. 모니터를 다시 꽂으면 원래 자리로 돌아가야 하기 때문이다.
    private func snapIntoWorkArea() {
        let oldTopLeft = compactTopLeft
        compactView.slotsPerRow = slotsPerRowForScreen(count: model.rows.count)
        // 칸 수가 바뀌었으면 창과 박스 네모도 함께 바꾼다.
        // 전에는 칸 수만 바꿔 창은 옛 크기로 남았고, 박스가 잘리거나 누르는 자리가 어긋났다.
        resizePanelToContent()
        let fixed = BoxPlacement.clamped(topLeft: oldTopLeft, size: compactBoxSize)
        panel.setFrameOrigin(panelOrigin(forBoxTopLeft: fixed))
        if detailShown { placeDetail() }
    }

    private func workArea() -> WorkArea {
        let screen = BoxPlacement.bestScreen(for: compactBoxFrame)
            ?? NSScreen.main ?? NSScreen.screens.first
        return WorkArea(visibleFrame: screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    private func placeDetail() {
        let work = workArea()
        let local = work.toLocal(screenTopLeft: compactTopLeft)
        let full = BoxGeometry.detailHeight(for: model)
        let detailSize = CGSize(width: BoxMetrics.width(for: model), height: full)
        let placement = BoxGeometry.detailPlacement(
            compactTopLeft: local, compactSize: compactBoxSize,
            detailSize: detailSize, workArea: work.size
        )
        // 위아래 어디에도 안 들어가면 넓은 쪽 높이에 맞추고 본문만 스크롤한다.
        // 전에는 이 높이를 안 써서 상세가 화면 밖으로 잘렸다.
        let limit = placement.scrollHeight
        let height = limit.map { min(full, max(0, $0)) } ?? full
        applyDetailHeight(limit: limit == nil ? nil : height)
        let topLeft = work.toScreen(localTopLeft: placement.topLeft)
        detailPanel.setFrameOrigin(CGPoint(
            x: topLeft.x - BoxMetrics.shadowMargin,
            y: topLeft.y - height - BoxMetrics.shadowMargin
        ))
    }

    /// 상세의 높이 제한을 걸거나 푼다. 제한이 걸리면 본문이 스크롤된다.
    private func applyDetailHeight(limit: CGFloat?) {
        guard detailLimit != limit else { return }
        detailLimit = limit
        detailScroll = 0
        detailHost.rootView = DetailBoxView(model: model, maxHeight: limit, scrollOffset: 0, drawing: drawing)
        let size = CGSize(
            width: BoxMetrics.panelSize(for: model).width,
            height: (limit ?? BoxGeometry.detailHeight(for: model)) + BoxMetrics.shadowMargin * 2
        )
        detailHost.frame = CGRect(origin: .zero, size: size)
        detailPanel.setContentSize(size)
    }

    // MARK: - 마우스

    private func wireEvents() {
        eventView.onHoverChanged = { [weak self] inside in
            guard let self else { return }
            hovering = inside
            // 버튼을 누른 채 지나갈 때는(끌기 중 포함) 상세를 띄우지 않는다.
            // 모두 껐을 때는 보일 상세가 없다.
            if inside, !showsEmptyBox, !menuOpen, NSEvent.pressedMouseButtons == 0 { scheduleDetail() }
            else { cancelAndHideDetail() }
        }
        eventView.onMouseDown = { [weak self] in
            // 주 버튼을 누르면 곧바로 예정을 취소하고 상세를 치운다.
            self?.cancelAndHideDetail()
        }
        eventView.onDragBegan = { [weak self] in
            guard let self else { return }
            cancelAndHideDetail()
            stickyScreen = BoxPlacement.bestScreen(for: compactBoxFrame) ?? NSScreen.main
        }
        eventView.onDragEnded = { [weak self] in
            guard let self else { return }
            BoxPlacement.save(topLeft: compactTopLeft, defaults: defaults)
            stickyScreen = nil
        }
        eventView.onScroll = { [weak self] delta in
            self?.scrollDetail(by: delta)
        }
        eventView.onPrimaryClick = { [weak self] event in
            // «AI 켜기»만 보일 때는 기본 클릭도 오른쪽 클릭과 같은 메뉴를 연다.
            guard let self, showsEmptyBox, let menu else { return }
            cancelAndHideDetail()
            NSMenu.popUpContextMenu(menu, with: event, for: eventView)
        }
        eventView.clampWindowOrigin = { [weak self] proposed in
            guard let self else { return proposed }
            let size = compactBoxSize
            let boxTopLeft = CGPoint(
                x: proposed.x + CompactMetrics.shadowMargin,
                y: proposed.y + CompactMetrics.shadowMargin + size.height
            )
            let boxFrame = BoxPlacement.boxFrame(topLeft: boxTopLeft, size: size)
            // 겹치는 화면이 있으면 그 화면으로 옮겨 가고, 잠깐 아무 화면과도 안 겹치는
            // 순간에는 끌기 시작한 화면을 그대로 쓴다(다른 모니터로 튀지 않게).
            if let found = BoxPlacement.bestScreen(for: boxFrame) { stickyScreen = found }
            let screen = stickyScreen ?? NSScreen.main
            let fixed = BoxPlacement.clamped(topLeft: boxTopLeft, size: size, on: screen)
            return panelOrigin(forBoxTopLeft: fixed)
        }
    }

    /// 메뉴 열고 닫힘은 길이 넷이라 여기 한곳에서만 받는다.
    private func wireMenuWatcher() {
        menuWatcher.onNeedsUpdate = { [weak self] menu in
            self?.onMenuNeedsUpdate?(menu)
        }
        menuWatcher.onWillOpen = { [weak self] in
            self?.menuOpen = true
            self?.cancelAndHideDetail()
        }
        menuWatcher.onDidClose = { [weak self] in
            guard let self else { return }
            menuOpen = false
            // 메뉴를 닫은 뒤 포인터가 아직 박스 안이면 머무름을 다시 센다.
            guard hovering, !showsEmptyBox, NSEvent.pressedMouseButtons == 0 else { return }
            scheduleDetail()
        }
    }

    /// 화면이 좁아 상세에 높이 제한이 걸렸을 때만, 박스 위 휠로 본문을 민다.
    private func scrollDetail(by delta: CGFloat) {
        guard detailShown, let limit = detailLimit else { return }
        let range = DetailBoxView.scrollRange(model: model, maxHeight: limit)
        guard range > 0 else { return }
        // 아래로 굴리면(델타 음수) 아래 내용이 보이게 올린다.
        let next = min(max(0, detailScroll - delta), range)
        guard next != detailScroll else { return }
        detailScroll = next
        detailHost.rootView = DetailBoxView(model: model, maxHeight: limit, scrollOffset: next, drawing: drawing)
    }

    private func scheduleDetail() {
        dwellTimer?.invalidate()
        guard !menuOpen else { dwellTimer = nil; return }
        let timer = Timer(timeInterval: HoverTiming.dwell, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.hovering, NSEvent.pressedMouseButtons == 0 else { return }
                self.showDetail()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dwellTimer = timer
    }

    private func cancelAndHideDetail() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        guard detailShown else { return }
        detailShown = false
        fade(detailPanel, to: 0)
    }

    private func showDetail() {
        // 메뉴가 열려 있으면 그 위로 상세가 뜨지 않게 한다.
        guard !detailShown, !menuOpen else { return }
        detailShown = true
        placeDetail()
        fade(detailPanel, to: 1)
    }

    private func fade(_ window: NSWindow, to alpha: CGFloat) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !reduceMotion else {
            window.alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = HoverTiming.fade
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = alpha
        }
    }

    // MARK: - 설정

    func applyAlwaysOnTop(_ on: Bool) {
        panel.level = on ? .floating : .normal
        detailPanel.level = panel.level
    }

    func closeDetailNow() {
        cancelAndHideDetail()
    }
}
