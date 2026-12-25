import AppKit
import SwiftUI
import UsageBoxCore

/// «다른 AI 추가» 창의 치수.
enum AddAIMetrics {
    static let width: CGFloat = 552
    static let height: CGFloat = 521
    static let cornerRadius: CGFloat = 14
    static let titleHeight: CGFloat = 46

    static let bodyPaddingX: CGFloat = 24
    static let bodyPaddingY: CGFloat = 15
    static let rowGap: CGFloat = 10

    static let labelWidth: CGFloat = 84
    static let labelGap: CGFloat = 10
    static let fieldWidth: CGFloat = 410
    static let fieldHeight: CGFloat = 31
    static let fieldRadius: CGFloat = 6

    static let letterFieldWidth: CGFloat = 48
    static let previewSide: CGFloat = 26

    /// «결과에서» 표.
    static let percentColumn: CGFloat = 175
    static let resetColumn: CGFloat = 225
    static let tableColumnGap: CGFloat = 10
    static let tableRowGap: CGFloat = 9

    static let resultWidth: CGFloat = 504
    static let resultHeight: CGFloat = 66
    static let resultRadius: CGFloat = 8
    static let resultPaddingX: CGFloat = 14
    static let resultGlyph: CGFloat = 19

    static let footerRule: CGFloat = 1
    static let footerPaddingY: CGFloat = 14
    static let buttonHeight: CGFloat = 30
    static let buttonGap: CGFloat = 9
}

enum AddAIColor {
    static let background = Color(hex: 0xFAFBFD)
    static let ink = Color(hex: 0x1C293C)
    static let help = Color(hex: 0x526278)
    static let fieldBorder = Color(hex: 0xC5CDD7)
    static let badField = Color(hex: 0xC34034)
    static let primaryButton = Color(hex: 0x1265D9)

    static let resultIdle = Color(hex: 0xEAF0F7)
    static let resultGood = Color(hex: 0xDFF5ED)
    static let resultBad = Color(hex: 0xFFEBE8)
}

/// 결과 영역의 상태.
enum ProbeTestState: Equatable {
    case idle
    case running
    case success(title: String, detail: String)
    case failure(title: String, detail: String, field: ProbeField?)

    var canSave: Bool { if case .success = self { return true } else { return false } }
    var isRunning: Bool { self == .running }
}

/// 추가 창의 값과 동작. 검사는 Core의 AddAIDraft가 한다.
@MainActor
final class AddAIModel: ObservableObject {
    @Published var draft = AddAIDraft() {
        didSet {
            // 입력이 바뀌면 성공 판정을 지우고 시험 전으로 돌아간다.
            guard draft != oldValue, !state.isRunning, state != .idle else { return }
            state = .idle
            // 고치는 순간 붉은 테두리도 지운다. 전에는 다시 시험할 때까지 남았다.
            badField = nil
        }
    }
    @Published var state: ProbeTestState = .idle
    /// 테두리를 붉게 칠할 칸.
    @Published var badField: ProbeField?
    /// 고른 앱의 이름(화면 표시용).
    @Published var appName: String?
    /// 박스에 이미 한도만큼 켜져 있나. 창이 열린 사이 바뀌면 다시 받는다.
    /// **표시만 이 값으로 한다.** 켤지 말지는 저장하는 순간 설정이 정한다.
    @Published var boxIsFull: Bool

    let isNameTaken: (String) -> Bool
    var onAdd: ((UsageItem, [LimitReading]) -> Void)?
    var onCancel: (() -> Void)?

    /// 시험에 성공한 값. 저장할 때 첫 조회로 쓴다.
    private var passed: [LimitReading] = []
    /// 시험한 초안. **이것과 같은 초안만 저장한다**(시험하지 않은 명령이 저장되지 않게).
    private var tested: AddAIDraft?
    private var running: Task<Void, Never>?
    /// 돌고 있는 명령의 손잡이. 취소·창 닫기 때 자식 프로세스 그룹까지 끝낸다.
    private var runningCancel: CommandCancel?

    init(isNameTaken: @escaping (String) -> Bool, boxIsFull: Bool = false) {
        self.isNameTaken = isNameTaken
        self.boxIsFull = boxIsFull
    }

    /// 한도가 찼으면 «추가»(꺼진 채로), 아니면 «추가하고 켜기».
    var saveButtonTitle: String { boxIsFull ? "추가" : "추가하고 켜기" }

    /// 한도가 찼을 때 버튼 위에 보이는 안내.
    var limitNotice: String? {
        guard boxIsFull else { return nil }
        return "이미 \(ItemConfig.maxEnabled)개가 켜져 있어 꺼진 상태로 추가합니다. 하나를 끄고 켜세요."
    }

    var testButtonTitle: String {
        switch state {
        case .idle, .running: return "한 번 시험"
        default: return "다시 시험"
        }
    }

    // MARK: - 마크

    func editLetter(_ text: String) {
        // 공백만 지운다. **글자를 버리지 않는다**: 한 글자로 자르면 한글 조합이
        // 중간에 끊긴다(ㄴ+ㅏ를 치는 사이 둘째 글자가 사라져 «나»가 안 된다).
        // 두 글자 이상이면 시험할 때 «마크는 한 글자로»로 알려 준다.
        draft.letter = text.filter { !$0.isWhitespace }
        draft.letterEdited = true
        draft.appPath = nil
        appName = nil
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "마크로 쓸 앱 고르기"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        // 취소하면 기존 선택을 그대로 둔다.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draft.appPath = url.path
        appName = url.deletingPathExtension().lastPathComponent
    }

    // MARK: - 시험

    func test() {
        guard !state.isRunning else { return }   // 한 번 누르면 한 번만 실행한다
        if let problem = draft.validate(isNameTaken: isNameTaken) {
            badField = problem.field
            state = .failure(title: "시험 실패", detail: problem.message, field: problem.field)
            return
        }
        guard let probe = draft.probe() else {
            badField = .command
            state = .failure(title: "시험 실패", detail: "조회 명령을 한 줄로 입력하세요", field: .command)
            return
        }

        badField = nil
        state = .running
        let sent = draft
        let cancel = CommandCancel()
        runningCancel = cancel
        running = Task { [weak self] in
            let outcome = await Self.run(probe, cancel: cancel)
            guard let self, !Task.isCancelled else { return }
            defer {
                running = nil
                runningCancel = nil
            }
            // 도는 사이 초안이 바뀌었으면 이 결과는 지금 초안의 것이 아니다. 다시 시험하게 한다.
            guard draft == sent else {
                passed = []
                state = .idle
                return
            }
            switch outcome {
            case .success(let readings):
                passed = readings
                tested = sent
                state = .success(
                    title: "시험 성공",
                    detail: ProbeResultText.success(readings: readings, meaning: sent.meaning)
                )
                badField = nil
            case .stopped:
                // 우리가 멈췄다(창을 닫거나 «취소»). 실패로 보이지 않게 그대로 둔다.
                passed = []
                state = .idle
                badField = nil
            case .failure(let title, let message, let field, _):
                passed = []
                state = .failure(title: title, detail: message, field: field)
                badField = field
            }
        }
    }

    /// 조회는 막히는 일이라 따로 돌린다.
    private static func run(_ probe: CustomProbe, cancel: CommandCancel) async -> ProbeRunner.Outcome {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: ProbeRunner.run(probe, cancel: cancel))
            }
        }
    }

    /// 시험을 멈춘다. **Task만 지우지 않고** 돌고 있는 명령도 그룹째 끝낸다.
    /// 전에는 창을 닫아도 자식이 시간 제한(15초)까지 계속 돌았다.
    func cancelTest() {
        runningCancel?.cancel()
        runningCancel = nil
        running?.cancel()
        running = nil
        state = .idle
    }

    // MARK: - 저장

    func save() {
        guard state.canSave, !passed.isEmpty, let tested, draft == tested else { return }
        let id = "custom.\(UUID().uuidString)"
        guard let item = tested.item(id: id) else { return }
        onAdd?(item, passed)
        onCancel?()
    }

    func cancel() {
        runningCancel?.cancel()
        runningCancel = nil
        running?.cancel()
        running = nil
        onCancel?()
    }
}

/// 키보드 입력을 받는 일반 창.
@MainActor
final class AddAIWindowController {
    private let window: EscapableWindow
    private let model: AddAIModel
    /// 창 닫힘 알림을 받는 표. 안 떼면 창을 열 때마다 쌓인다.
    private var closeObserver: NSObjectProtocol?

    init(
        isNameTaken: @escaping (String) -> Bool,
        boxIsFull: Bool = false,
        onAdd: @escaping (UsageItem, [LimitReading]) -> Void,
        onClose: @escaping () -> Void
    ) {
        let m = AddAIModel(isNameTaken: isNameTaken, boxIsFull: boxIsFull)
        model = m

        window = EscapableWindow(
            contentRect: CGRect(x: 0, y: 0, width: AddAIMetrics.width, height: AddAIMetrics.height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        // Esc는 «취소»와 같다. 진행 중인 시험을 끝내고 초안을 버린다.
        window.onCancel = { [weak m] in MainActor.assumeIsolated { m?.cancel() } }
        window.title = "다른 AI 추가"
        window.contentView = NSHostingView(rootView: AddAIView(model: m))
        window.isReleasedWhenClosed = false
        window.center()
        // 작은 화면에서도 제목과 버튼은 남게 최소 크기를 둔다.
        window.minSize = CGSize(width: AddAIMetrics.width, height: 320)

        m.onAdd = onAdd
        m.onCancel = { [weak self] in
            self?.window.close()
            onClose()
        }

        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            // 창을 닫으면 진행 중인 시험을 중단하고 초안을 버린다.
            MainActor.assumeIsolated {
                m.cancelTest()
                self?.removeCloseObserver()
                onClose()
            }
        }
    }

    private func removeCloseObserver() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
    }

    deinit {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    /// 창이 열린 사이 켠 수가 바뀌면 알린다(버튼 글과 안내가 지금 상태를 보이게).
    func setBoxFull(_ full: Bool) { model.boxIsFull = full }

    func bringToFront() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
