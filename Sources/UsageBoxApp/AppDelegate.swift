import AppKit
import UsageBoxCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private let configStore = UserDefaults.standard
    private var config: ItemConfig
    private let engine: UsageEngine
    private var controller: BoxWindowController?
    private var timer: Timer?
    /// 명령은 안 돌리고 «오래된 값» 같은 시각에 걸린 표시만 다시 계산하는 시계.
    private var displayTimer: Timer?
    /// 설정이 바뀐 차례. 엔진에 함께 넘겨 **늦게 온 설정이 새 설정을 덮지 않게** 한다.
    private var configSeq = 0
    /// 박스에 그릴 모델을 받는 문지기. 옛 판은 여기서 걸러진다.
    private let presenter = ModelPresenter()
    /// 열려 있는 «다른 AI 추가» 창.
    private var addWindow: AddAIWindowController?
    /// 배경 조절.
    private let backgroundStore = BackgroundStore(defaults: .standard)
    private let backgroundModel: BackgroundModel
    private var backgroundWindow: BackgroundWindowController?
    /// 작업별 비중. 메뉴에서 켜야만 기록을 읽는다.
    private let taskShare = TaskShareCenter()
    private lazy var updater = AppUpdater(defaults: defaults) { [weak self] in self?.isIdle ?? false }

    override init() {
        let store = ItemConfigStore(defaults: .standard)
        let loaded = store.load()
        config = loaded
        engine = UsageEngine(config: loaded)
        let saved = BackgroundStore(defaults: .standard).load()
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        backgroundModel = BackgroundModel(settings: saved, reduceTransparency: reduce)
        BoxPalette.current = .make(saved, reduceTransparency: reduce)
        super.init()
        backgroundModel.onChange = { [weak self] s in
            MainActor.assumeIsolated { self?.applyBackground(s, save: true) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // Dock에 안 나온다 (LSUIElement와 같은 뜻)

        let c = BoxWindowController(model: BoxModel.loading(items: config.enabledItems), defaults: defaults)
        c.onMenuNeedsUpdate = { [weak self] menu in self?.fill(menu) }
        c.menu = makeMenu()
        controller = c
        presenter.draw = { [weak c] model in c?.update(model: model) }
        taskShare.onChange = { [weak c] shares in c?.setTaskShares(shares) }
        applyTaskShare()

        Task {
            // 어디서 시작한 조회든 끝나면 화면이 갱신되게, 엔진이 새 판을 밀어 주게 한다.
            await self.engine.onNewModel { model in
                Task { @MainActor [weak self] in self?.presenter.present(model) }
            }
            await self.loadStoredThenRefresh()
        }
        startTimer()
        startDisplayTimer()
        Settings.restoreLaunchAtLogin(defaults)
        updater.checkIfDue()

        // «투명도 줄이기»가 바뀌면 다시 읽어 바로 반영한다. 저장값은 건드리지 않는다.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.backgroundModel.reduceTransparency =
                    NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                self.applyBackground(self.backgroundModel.settings, save: false)
            }
        }

        // 잠자기에서 깨면 옛 값 표시를 먼저 반영하고(바로 «오래된 값»으로 보이게) 조회한다.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshDisplayOnly()
                self?.refreshNow()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        displayTimer?.invalidate()
        displayTimer = nil
        // 조회 중이던 자식이 있으면 그룹째 끝내라고 알린다(거두지는 않는다).
        LiveChildren.terminateAll()
    }

    // MARK: - 조회

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: StatePolicy.default.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        t.tolerance = 20
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 1분마다 지금 시각으로 화면 상태만 다시 계산한다. 명령은 돌리지 않는다.
    private func startDisplayTimer() {
        displayTimer?.invalidate()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplayOnly() }
        }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        displayTimer = t
    }

    /// 보관된 값을 지금 시각으로 다시 읽어 표시만 바꾼다(조회 없음).
    private func refreshDisplayOnly() {
        Task { [weak self] in
            guard let self else { return }
            self.presenter.present(await self.engine.currentModel())
        }
    }

    private func loadStoredThenRefresh() async {
        // 저장해 둔 마지막 성공 값부터 보여 주고,
        presenter.present(await engine.currentModel())
        await refresh()
    }

    private var isIdle: Bool {
        addWindow == nil && NSApp.modalWindow == nil && controller?.menuOpen != true && backgroundWindow?.isOpen != true
    }

    private func refreshNow() {
        updater.checkIfDue()
        taskShare.refresh()
        Task { await self.refresh() }
    }

    /// 화면은 **그 순간의 엔진 모델**만 그린다. 조회 결과는 엔진이 밀어 준다(onNewModel).
    private func refresh() async {
        // 조회를 시작하기 전에 지금 시각으로 표시를 한 번 맞춘다.
        presenter.present(await engine.currentModel())
        await engine.refresh()
    }

    // MARK: - 오른쪽 누르기 메뉴

    /// 메뉴는 열릴 때마다 다시 짠다. 체크와 «지우기» 하위 메뉴가 늘 지금 설정과 맞게.
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // 대리자는 BoxWindowController가 맨다(열고 닫힘을 한곳에서 받으려고).
        fill(menu)
        return menu
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()

        let title = NSMenuItem(title: ItemConfig.menuTitle, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        // 줄마다 체크와 «누를 수 있나»는 설정이 정한다(ItemConfig.menuLines).
        // 한도가 차면 꺼진 항목은 흐려지고, 켠 것은 언제나 끌 수 있다.
        for row in config.menuLines {
            let line = NSMenuItem(title: row.name, action: #selector(menuToggleItem(_:)), keyEquivalent: "")
            line.target = self
            line.representedObject = row.id
            line.state = row.isOn ? .on : .off
            line.isEnabled = row.isEnabled
            line.image = ProviderMark.menuIcon(for: row.item)
            menu.addItem(line)
        }

        menu.addItem(.separator())

        let add = NSMenuItem(title: "＋ 다른 AI 추가…", action: #selector(menuAddAI), keyEquivalent: "")
        add.target = self
        menu.addItem(add)

        // AI가 모두 꺼져 있어도 배경은 조절할 수 있다.
        let background = NSMenuItem(title: "배경 조절…", action: #selector(menuBackground), keyEquivalent: "")
        background.target = self
        menu.addItem(background)

        let share = NSMenuItem(title: TaskShareText.menuTitle, action: #selector(menuToggleTaskShare), keyEquivalent: "")
        share.target = self
        share.state = Settings.taskShare(defaults) ? .on : .off
        menu.addItem(share)

        // 직접 추가한 AI가 있을 때만 지우기 하위 메뉴를 둔다. 기본 다섯은 지울 수 없다.
        if !config.custom.isEmpty {
            let remove = NSMenuItem(title: "추가한 AI 지우기", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            for item in config.custom {
                let line = NSMenuItem(title: item.name, action: #selector(menuRemoveItem(_:)), keyEquivalent: "")
                line.target = self
                line.representedObject = item.id
                sub.addItem(line)
            }
            remove.submenu = sub
            menu.addItem(remove)
        }

        menu.addItem(.separator())

        let refresh = NSMenuItem(title: "지금 새로고침", action: #selector(menuRefresh), keyEquivalent: "")
        refresh.target = self
        // 켠 것이 없으면 조회할 것도 없다.
        refresh.isEnabled = !config.enabledItems.isEmpty
        menu.addItem(refresh)

        let onTop = NSMenuItem(title: "항상 위", action: #selector(menuToggleOnTop), keyEquivalent: "")
        onTop.target = self
        onTop.state = Settings.alwaysOnTop(defaults) ? .on : .off
        menu.addItem(onTop)

        let login = NSMenuItem(title: "로그인할 때 자동 실행", action: #selector(menuToggleLogin), keyEquivalent: "")
        login.target = self
        login.state = Settings.launchAtLogin ? .on : .off
        login.isEnabled = Settings.launchAtLoginAvailable
        menu.addItem(login)

        let update = NSMenuItem(title: updater.menuTitle, action: #selector(menuToggleUpdate), keyEquivalent: "")
        update.target = self
        update.state = updater.isAvailable && Settings.autoUpdate(defaults) ? .on : .off
        update.isEnabled = updater.isAvailable
        menu.addItem(update)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "종료", action: #selector(menuQuit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: - 켜고 끄기

    /// 행 전체를 한 번 누르면 체크가 바뀌고 메뉴가 닫힌다. 확인창은 없다.
    @objc private func menuToggleItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        // 한도가 차 있으면 켜지지 않는다(메뉴에서도 눌리지 않지만 여기서도 막는다).
        guard config.toggle(id) else { return }
        // 켰으면 설정 반영 **다음에** 조회한다. 따로 띄우면 순서가 보장되지 않아,
        // 옛 설정으로 돈 조회가 끈 AI를 되살릴 수 있었다.
        applyConfig(thenRefresh: config.isEnabled(id))
    }

    /// 설정을 저장하고 박스와 수집부에 반영한다. 필요하면 이어서 조회까지 한 줄로 한다.
    ///
    /// 차례 번호를 함께 넘겨, 두 Task가 뒤바뀐 차례로 들어와도 엔진이 **옛 설정을
    /// 무시**하게 한다. 그린 결과를 버리는 세대 검사는 없앴다 — 엔진 모델에는 지금
    /// 설정의 항목만 담기므로, 조회 중에 새로 켠 AI의 결과도 버려지지 않는다.
    private func applyConfig(thenRefresh: Bool = false) {
        ItemConfigStore(defaults: configStore).save(config)
        configSeq += 1
        let seq = configSeq
        addWindow?.setBoxFull(config.isFull)
        applyTaskShare()
        Task { [config] in
            await self.engine.apply(config: config, seq: seq)
            guard thenRefresh else { return }
            await self.engine.refresh()
        }
    }

    private func applyTaskShare() {
        taskShare.apply(isOn: Settings.taskShare(defaults), items: config.enabledItems)
    }

    @objc private func menuToggleTaskShare() {
        Settings.toggleTaskShare(defaults) {
            let alert = NSAlert()
            alert.messageText = "작업 제목과 폴더 이름, 봇 이름이 화면에 보여요."
            alert.informativeText = "화면을 공유할 때 다른 사람도 볼 수 있어요."
            alert.addButton(withTitle: "켜기")
            alert.addButton(withTitle: "취소")
            // Dock에 없는 앱이라 앞으로 가져오지 않으면 다른 앱의 창 뒤에 뜰 수 있다.
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
        applyTaskShare()
    }

    /// 배경 조절 창을 연다. 박스와 겹치지 않게 놓는다.
    @objc private func menuBackground() {
        let c = backgroundWindow ?? BackgroundWindowController(model: backgroundModel)
        backgroundWindow = c
        c.show(avoiding: controller?.boxScreenFrame, on: controller?.currentScreen)
    }

    /// 바뀐 값을 저장하고 박스와 열린 상세를 같은 프레임에 다시 그린다.
    private func applyBackground(_ s: BackgroundSettings, save: Bool) {
        if save { backgroundStore.save(s) }
        BoxPalette.current = .make(s, reduceTransparency: backgroundModel.reduceTransparency)
        controller?.redraw()
    }

    @objc private func menuAddAI() {
        if let addWindow {
            addWindow.bringToFront()
            return
        }
        let w = AddAIWindowController(
            isNameTaken: { [weak self] name in self?.config.hasName(name) ?? false },
            boxIsFull: config.isFull,
            onAdd: { [weak self] item, readings in self?.addItem(item, firstReadings: readings) },
            onClose: { [weak self] in self?.addWindow = nil }
        )
        addWindow = w
        w.bringToFront()
    }

    /// 시험에 성공한 항목을 목록 끝에 켠 채로 더하고, 시험 결과를 첫 조회로 쓴다.
    private func addItem(_ item: UsageItem, firstReadings: [LimitReading]) {
        // 한도가 차 있으면 꺼진 채로 들어간다. 시험에서 받은 값은 그대로 넣어 둬서
        // 나중에 켜면 바로 보인다.
        config.add(item)
        ItemConfigStore(defaults: configStore).save(config)
        configSeq += 1
        let seq = configSeq
        Task { [config] in
            await self.engine.apply(config: config, seq: seq)
            // seed가 새 판을 밀어 주므로 여기서 따로 그리지 않는다.
            await self.engine.seed(id: item.id, readings: firstReadings)
        }
    }

    /// 직접 추가한 항목 지우기. 한 번 묻고 설정과 저장된 값을 함께 버린다.
    @objc private func menuRemoveItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let item = config.custom.first(where: { $0.id == id }) else { return }

        let alert = NSAlert()
        alert.messageText = "'\(item.name)'를 지울까요?"
        alert.informativeText = "설정과 저장된 사용량을 함께 지웁니다."
        alert.addButton(withTitle: "지우기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        config.remove(id: id)
        applyConfig()
    }

    @objc private func menuRefresh() { refreshNow() }

    @objc private func menuToggleOnTop(_ sender: NSMenuItem) {
        let next = !Settings.alwaysOnTop(defaults)
        Settings.setAlwaysOnTop(next, defaults)
        sender.state = next ? .on : .off
        controller?.applyAlwaysOnTop(next)
    }

    @objc private func menuToggleLogin(_ sender: NSMenuItem) {
        let next = !Settings.launchAtLogin
        if let problem = Settings.setLaunchAtLogin(next) {
            let alert = NSAlert()
            alert.messageText = "자동 실행을 바꾸지 못했습니다"
            alert.informativeText = problem
            alert.runModal()
        }
        sender.state = Settings.launchAtLogin ? .on : .off
    }

    @objc private func menuToggleUpdate(_ sender: NSMenuItem) {
        let next = !Settings.autoUpdate(defaults)
        Settings.setAutoUpdate(next, defaults)
        sender.state = next ? .on : .off
        if next { updater.checkNow() }
    }

    @objc private func menuQuit() { NSApp.terminate(nil) }
}
