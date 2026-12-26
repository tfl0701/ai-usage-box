import AppKit
import SwiftUI
import UsageBoxCore

enum CLI {
    static let usage = """
    사용량 — 바탕화면 AI 사용량 박스

      사용량                       창을 띄운다
      사용량 --print               화면 없이, 켜 둔 AI의 결과를 한 번 출력한다
      사용량 --snapshot <png> --live
                                   켜 둔 AI를 한 번 조회해 실제 사용량을 그림으로 저장한다
      사용량 --snapshot <png> --scene <이름>
                                   표본 장면을 그린다 (\((SnapshotScenes.names + TaskShareScenes.names).joined(separator: ", ")))
      사용량 --snapshot-all <폴더>  표본 장면을 모두 그린다
             … --photo <그림>      사진 바탕 장면(bg-photo-…)의 뒤에 깔 그림
      사용량 --measure [초]         창을 띄우지 않고 같은 View와 아이콘을 올린 뒤
                                   메모리를 재고 그만큼 머문다(기본 15초)
      사용량 --help                이 도움말
    """

    /// 그림에 무엇을 담을지. **실제 사용량은 `--live`를 적었을 때만** 담는다.
    enum SnapshotSource: Equatable {
        case live
        case scene(String)
    }

    /// 인수를 읽어 정한 할 일. 실제로 하는 것은 main.swift다.
    enum Action: Equatable {
        case app
        case help
        case print
        case snapshot(path: String, source: SnapshotSource, photo: String?)
        case snapshotAll(directory: String, photo: String?)
        case measure(seconds: Double)
        /// 잘못 적었다. 아무 일도 하지 않고 안내만 한 뒤 종료 코드 2로 끝낸다.
        case invalid(String)
    }

    /// 받는 옵션 전부. 여기 없는 것은 모두 거절한다.
    enum Option: String, CaseIterable {
        case help = "--help"
        case print = "--print"
        case snapshot = "--snapshot"
        case snapshotAll = "--snapshot-all"
        case measure = "--measure"
        case scene = "--scene"
        case live = "--live"
        case photo = "--photo"

        init?(argument: String) {
            self.init(rawValue: argument == "-h" ? "--help" : argument)
        }

        /// 뒤에 오는 값의 수.
        var valueCount: ClosedRange<Int> {
            switch self {
            case .help, .print, .live: return 0...0
            case .measure: return 0...1
            case .snapshot, .snapshotAll, .scene, .photo: return 1...1
            }
        }

        /// 혼자서 할 일을 정하는 옵션인가. 이런 옵션은 한 번에 하나만 쓴다.
        var isCommand: Bool { ![.scene, .live, .photo].contains(self) }
    }

    /// 머무는 시간의 기본값과 상한(하루).
    static let defaultMeasureSeconds: Double = 15
    static let maxMeasureSeconds: Double = 86_400

    /// 무엇을 할지 정한다. 조회도 저장도 하지 않으므로 시험에서 그대로 부를 수 있다.
    ///
    /// 모르는 것은 무시하지 않고 거절한다.
    static func action(for args: [String]) -> Action {
        if isSystemLaunch(args) { return .app }

        var values: [Option: String] = [:]   // 값 없이 온 옵션은 빈 글로 둔다.
        var i = 0
        while i < args.count {
            let arg = args[i]
            guard let option = Option(argument: arg) else { return .invalid(unknown(arg)) }
            guard values[option] == nil else { return .invalid("같은 옵션을 두 번 적었습니다: \(option.rawValue)") }
            values[option] = ""
            i += 1

            guard option.valueCount.upperBound > 0 else { continue }
            let next = i < args.count ? args[i] : nil
            // --measure 뒤에는 값을 안 적어도 된다. 다음이 옵션이면 값은 없는 것이다.
            if option.valueCount.lowerBound == 0, next == nil || Option(argument: next!) != nil { continue }
            guard let next, !isBlank(next), option == .measure || !startsWithDash(next) else {
                return .invalid("\(option.rawValue) 뒤에 값이 필요합니다. 사용법은 --help로 봅니다.")
            }
            values[option] = next
            i += 1
        }
        return action(for: values)
    }

    /// 읽은 옵션들이 함께 쓸 수 있는 것인지 보고 할 일로 바꾼다.
    private static func action(for values: [Option: String]) -> Action {
        let commands = Option.allCases.filter { $0.isCommand && values[$0] != nil }
        guard commands.count <= 1 else {
            return .invalid("함께 쓸 수 없습니다: \(commands.map(\.rawValue).joined(separator: ", "))")
        }
        let command = commands.first
        if values[.scene] != nil, command != .snapshot {
            return .invalid("--scene은 --snapshot <png>와 함께 씁니다.")
        }
        if values[.live] != nil, command != .snapshot {
            return .invalid("--live는 --snapshot <png>와 함께 씁니다.")
        }
        if values[.photo] != nil, command != .snapshotAll, values[.scene] == nil {
            return .invalid("--photo는 --snapshot-all이나 --scene과 함께 씁니다.")
        }

        switch command {
        case .help: return .help
        case .print: return .print
        case .snapshotAll: return .snapshotAll(directory: values[.snapshotAll]!, photo: values[.photo])
        case .snapshot:
            let source: SnapshotSource
            switch (values[.scene], values[.live] != nil) {
            case (let scene?, false): source = .scene(scene)
            case (nil, true): source = .live
            default: return .invalid(snapshotNotice)
            }
            return .snapshot(path: values[.snapshot]!, source: source, photo: values[.photo])
        case .measure:
            let text = values[.measure]!
            if text.isEmpty { return .measure(seconds: defaultMeasureSeconds) }
            // nan은 어떤 범위에도 들지 않으므로 여기서 함께 걸린다.
            guard let seconds = Double(text), (0...maxMeasureSeconds).contains(seconds) else {
                return .invalid("--measure 뒤에는 0부터 \(Int(maxMeasureSeconds))까지의 초를 적으세요.")
            }
            return .measure(seconds: seconds)
        case .scene, .live, .photo, nil:
            return .invalid("할 일이 없습니다. 사용법은 --help로 봅니다.")
        }
    }

    static let snapshotNotice = """
    그림에 무엇을 담을지 하나만 고르세요.
      --snapshot <png> --scene <이름>   지어낸 값으로 표본 장면을 그린다 (예: --scene no-icon)
      --snapshot <png> --live           켜 둔 AI를 조회해 실제 사용량을 그린다
    """

    /// 인수가 없거나, macOS가 앱을 켤 때 붙이는 것(`-psn_…`, `-NS… 값`, `-Apple… 값`)만 있나.
    private static func isSystemLaunch(_ args: [String]) -> Bool {
        var i = 0
        while i < args.count {
            if args[i].hasPrefix("-psn_") {
                i += 1
            } else if args[i].hasPrefix("-NS") || args[i].hasPrefix("-Apple"),
                      i + 1 < args.count, !isBlank(args[i + 1]), !startsWithDash(args[i + 1]) {
                i += 2
            } else {
                return false
            }
        }
        return true
    }

    private static func unknown(_ arg: String) -> String {
        if let equals = arg.firstIndex(of: "="), let option = Option(argument: String(arg[..<equals])) {
            // «--live=false»는 끄려던 것일 수 있다. --live를 권하지 않고 두 쓰는 법의 뜻을 보인다.
            if option == .live { return "--live에는 값을 붙이지 않습니다: \(arg)\n\(snapshotNotice)" }
            let takesValue = option.valueCount.upperBound > 0
            return "\(arg): 등호 없이 쓰세요. 예: \(option.rawValue)\(takesValue ? " 값" : "")"
        }
        let what = startsWithDash(arg) ? "모르는 옵션입니다" : "어디에 쓰는 값인지 모르겠습니다"
        return "\(what): \(arg)\n사용법은 --help로 봅니다."
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// 붙임표나 그와 닮은 글자(–, —, −)로 시작하나. 문서에서 복사하면 `--`가 «—»로 바뀌기도 한다.
    private static func startsWithDash(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first(where: { !$0.properties.isWhitespace }) else { return false }
        return first.properties.generalCategory == .dashPunctuation || first == "\u{2212}"
    }
}

/// 비동기 일을 동기 자리에서 기다린다(명령줄 모드 전용).
func waitFor<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
    let sem = DispatchSemaphore(value: 0)
    let box = UncheckedBox<T?>(nil)
    Task.detached {
        box.value = await body()
        sem.signal()
    }
    sem.wait()
    return box.value!
}

final class UncheckedBox<T>: @unchecked Sendable {
    var value: T
    init(_ v: T) { self.value = v }
}

/// 명령줄에서 한 번 조회하기. **앱에서 켜 둔 AI만** 조회한다.
/// 저장된 설정이 없으면 앱을 처음 켰을 때와 같은 기본 넷을 본다.
/// 설정도 상태 파일도 고치지 않는다.
enum LiveQuery {
    static func model(
        defaults: UserDefaults = .standard,
        makeJobs: @escaping @Sendable ([UsageItem]) -> [any UsageJob] = { JobPlanner.jobs(for: $0) }
    ) -> BoxModel {
        let config = ItemConfigStore(defaults: defaults).peek()
        return waitFor {
            await UsageEngine(config: config, store: nil, makeJobs: makeJobs).refresh()
        }
    }
}

enum PrintCommand {
    static let allOffNotice = "켜 둔 AI가 없습니다. 박스를 오른쪽 클릭해 «박스에 표시»에서 켜세요."

    /// 화면 없이 한 번 조회해 출력한다. 하나라도 값을 못 읽으면 1을 돌려준다.
    /// 모두 꺼져 있는 것은 실패가 아니므로 안내만 하고 0을 돌려준다.
    static func run() -> Int32 {
        let model = LiveQuery.model()
        print(text(for: model))
        let anyIssue = model.rows.contains { $0.issue != nil || $0.weekly == nil }
        return anyIssue ? 1 : 0
    }

    static func text(for model: BoxModel) -> String {
        if model.isEmpty { return allOffNotice }
        return model.rows.map { line(for: $0) }.joined(separator: "\n")
    }

    private static func line(for row: ItemRow) -> String {
        // 짧은 이름은 칸을 맞추고, 긴 이름(직접 추가한 AI)은 자르지 않는다.
        let short = row.item.shortName
        let name = short + String(repeating: " ", count: max(1, 7 - short.count))
        var parts: [String] = []

        if let w = row.weekly {
            parts.append(piece(label: "주간", reading: w))
        } else if row.isLoading {
            parts.append("조회 중")
        }
        if let f = row.fiveHour {
            parts.append(piece(label: "5시간", reading: f))
        }
        if let issue = row.issue {
            parts.append(UsageText.note(issue: issue, lastSuccessAt: row.lastSuccessAt, hasValue: !row.hasNoValue))
        }
        if parts.isEmpty { parts.append("값 없음") }
        return name + parts.joined(separator: " · ")
    }

    /// 표시 정수와 원래 값을 같이 낸다. 원래 명령 출력과 맞대어 보기 위함이다.
    private static func piece(label: String, reading: LimitReading) -> String {
        let p = UsageMath.displayPercent(reading.usedPercent)
        let raw = String(format: "%.2f", reading.usedPercent)
        let reset = reading.resetsAt == nil ? "시각 미확인" : UsageText.resetTime(reading.resetsAt)
        return "\(label) \(p)% (원래값 \(raw)) · 초기화 \(reset)"
    }
}

/// 그림 저장 전용. 좌상단 기준으로 자리를 잡으려고 뒤집어 둔다.
final class SnapshotCanvas: NSView {
    override var isFlipped: Bool { true }
}

enum SnapshotCommand {
    /// 앱 자신의 View를 그림으로 저장한다. 화면 녹화 권한이 필요 없다.
    static func run(path: String, source: CLI.SnapshotSource) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let target: SnapshotScene
        switch source {
        case .scene(let scene):
            guard let s = SnapshotScenes.scene(scene) ?? TaskShareScenes.scene(scene)
                ?? BackgroundSamples.scene(scene) else {
                FileHandle.standardError.write(Data("모르는 장면: \(scene)\n".utf8))
                return 2
            }
            target = s
        case .live:
            target = liveScene(model: LiveQuery.model())
        }

        guard write(target, to: path) else { return 1 }
        print("그림 저장: \(path)")
        return 0
    }

    /// 실제 사용량을 담은 그림. 공유하기 쉬운 그림이라 **작업 제목과 폴더 이름은 넣지 않는다**.
    /// 모두 꺼져 있으면 상세에 보일 줄이 없으므로 «AI 켜기» 박스만 그린다.
    static func liveScene(model: BoxModel) -> SnapshotScene {
        SnapshotScene(model: model, showsDetail: !model.isEmpty)
    }

    static func runAll(directory: String) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failed = 0
        for name in SnapshotScenes.names + TaskShareScenes.names + BackgroundSamples.names {
            guard let scene = SnapshotScenes.scene(name) ?? TaskShareScenes.scene(name)
                ?? BackgroundSamples.scene(name) else { continue }
            let path = dir.appendingPathComponent("\(name).png").path
            if write(scene, to: path) {
                print("그림 저장: \(path)")
            } else {
                FileHandle.standardError.write(Data("저장 실패: \(path)\n".utf8))
                failed += 1
            }
        }
        // 조절 창들. 창을 화면에 올리지 않고 그린다.
        for name in BackgroundScenes.names {
            let path = dir.appendingPathComponent("\(name).png").path
            if writeBackground(name, to: path) {
                print("그림 저장: \(path)")
            } else {
                FileHandle.standardError.write(Data("저장 실패: \(path)\n".utf8))
                failed += 1
            }
        }
        // «다른 AI 추가» 창의 세 상태. 창을 화면에 올리지 않고 그린다.
        for name in AddAIScenes.names {
            let path = dir.appendingPathComponent("\(name).png").path
            if writeAddAI(name, to: path) {
                print("그림 저장: \(path)")
            } else {
                FileHandle.standardError.write(Data("저장 실패: \(path)\n".utf8))
                failed += 1
            }
        }
        return failed == 0 ? 0 : 1
    }

    /// 배경 조절 창 한 상태를 그린다.
    private static func writeBackground(_ name: String, to path: String) -> Bool {
        guard let data = MainActor.assumeIsolated({ renderBackground(name) }) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }

    @MainActor
    private static func renderBackground(_ name: String) -> Data? {
        guard let model = BackgroundScenes.model(name) else { return nil }
        let host = NSHostingView(rootView: BackgroundView(model: model))
        host.frame = CGRect(x: 0, y: 0, width: BackgroundMetrics.width, height: 10)
        let size = CGSize(width: BackgroundMetrics.width, height: host.fittingSize.height)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// 추가 창 한 상태를 그린다.
    private static func writeAddAI(_ name: String, to path: String) -> Bool {
        guard let data = MainActor.assumeIsolated({ renderAddAI(name) }) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
    }

    @MainActor
    private static func renderAddAI(_ name: String) -> Data? {
        guard let model = AddAIScenes.model(name) else { return nil }
        let size = CGSize(width: AddAIMetrics.width, height: AddAIMetrics.height)
        let host = NSHostingView(rootView: AddAIView(model: model))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// 그림자까지 보이게 바탕을 깔고 여백을 둔다.
    private static let padding: CGFloat = 20
    private static let backdrop = NSColor(srgbRed: 0.84, green: 0.90, blue: 0.95, alpha: 1)

    /// 사진 바탕에 깔 그림. `--photo`로 경로를 준다. 없으면 검은 바탕이 된다.
    nonisolated(unsafe) static var photoPath: String?

    /// 회귀 시험이 같은 길로 재도록 열어 둔다(화면에는 아무것도 띄우지 않는다).
    @MainActor
    static func render(_ scene: SnapshotScene) -> Data? {
        // 그림마다 그 장면의 배경 조절 값으로 색을 갈아 끼운다.
        let saved = BoxPalette.current
        BoxPalette.current = .make(scene.background, reduceTransparency: scene.reduceTransparency)
        defer { BoxPalette.current = saved }

        var panel = scene.taskPanel
        let detailHeight = DetailBoxView.height(model: scene.model, panel: panel)
        let compact = CompactBoxView(model: scene.model, slotsPerRow: scene.slotsPerRow)
        compact.forceFallbackMarks = scene.fallbackMarks
        let compactBox = compact.boxSize

        let contentWidth = max(compactBox.width, BoxMetrics.width(for: scene.model))
        let contentHeight = compactBox.height
            + (scene.showsDetail ? BoxGeometry.gap + detailHeight : 0)
        let size = CGSize(width: contentWidth + padding * 2, height: contentHeight + padding * 2)

        let canvas = SnapshotCanvas(frame: CGRect(origin: .zero, size: size))
        canvas.wantsLayer = true
        switch scene.backdrop {
        case .page:  canvas.layer?.backgroundColor = backdrop.cgColor
        case .white: canvas.layer?.backgroundColor = NSColor.white.cgColor
        case .black: canvas.layer?.backgroundColor = NSColor.black.cgColor
        case .photo:
            canvas.layer?.backgroundColor = NSColor.black.cgColor
            if let path = photoPath, let image = NSImage(contentsOfFile: path) {
                canvas.layer?.contents = image
                canvas.layer?.contentsGravity = .resizeAspectFill
            }
        }

        // 작업별 비중을 켠 상세는 박스 가운데에 맞춰 위나 아래에 놓이고, 가리킨 칸으로 모서리를 내민다.
        let detailWidth = BoxMetrics.width(for: scene.model)
        let compactX = panel == nil ? 0 : max(0, (detailWidth - compactBox.width) / 2)
        let detailX = panel == nil ? 0 : max(0, (compactBox.width - detailWidth) / 2)
        let compactY = scene.detailAbove ? detailHeight + BoxGeometry.gap : 0
        let detailY = scene.detailAbove ? 0 : compactBox.height + BoxGeometry.gap
        if let index = scene.model.rows.firstIndex(where: { $0.id == panel?.item.id }) {
            let slot = BoxGeometry.slotCenterX(index, perRow: compact.slotsInRow)
            panel?.tip = .init(x: compactX + slot - detailX, isAtBottom: scene.detailAbove)
        }

        compact.frame = CGRect(
            origin: CGPoint(x: padding + compactX - CompactMetrics.shadowMargin,
                            y: padding + compactY - CompactMetrics.shadowMargin),
            size: compact.panelSize
        )
        canvas.addSubview(compact)

        if scene.showsDetail {
            let host = NSHostingView(rootView: DetailBoxView(model: scene.model, panel: panel))
            let detailSize = DetailBoxView.panelSize(model: scene.model, panel: panel)
            host.frame = CGRect(
                x: padding + detailX - BoxMetrics.shadowMargin,
                y: padding + detailY - BoxMetrics.shadowMargin,
                width: detailSize.width,
                height: detailSize.height
            )
            canvas.addSubview(host)
        }
        canvas.layoutSubtreeIfNeeded()

        // 화면 배율과 상관없이 늘 같은 크기로 나오게 1배로 그린다.
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private static func write(_ scene: SnapshotScene, to path: String) -> Bool {
        let data = MainActor.assumeIsolated { render(scene) }
        guard let data else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}

enum AppInstance {
    /// 두 번 켜도 하나만 돌게 한다.
    static func alreadyRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != me }
    }
}


// MARK: - 메모리 재기

/// **창을 화면에 올리지 않고** 평소 박스와 상세를 그려 아이콘까지 올린 뒤,
/// 그 상태의 메모리를 재고 잠시 머문다. 밖에서 `footprint -p <번호>`로도 잴 수 있다.
///
/// 보관 자료(state.json)와 저장된 위치는 건드리지 않는다. 표본 장면만 쓴다.
enum MeasureCommand {

    static func run(seconds: Double) -> Int32 {
        let 시작 = physFootprintMB()

        // 실제 앱이 띄울 때와 같은 View를 같은 길로 만든다(아이콘 포함).
        // 화면에는 올리지 않는다.
        let 붙잡기 = MainActor.assumeIsolated { () -> [Any] in
            var 보관: [Any] = []
            for 이름 in ["normal", "hover"] {
                guard let scene = SnapshotScenes.scene(이름) else { continue }
                let compact = CompactBoxView(model: scene.model)
                compact.frame = CGRect(origin: .zero, size: compact.panelSize)
                _ = compact.bitmapImageRepForCachingDisplay(in: compact.bounds).map {
                    compact.cacheDisplay(in: compact.bounds, to: $0)
                }
                보관.append(compact)
                if scene.showsDetail {
                    let host = NSHostingView(rootView: DetailBoxView(model: scene.model))
                    host.frame = CGRect(origin: .zero, size: BoxMetrics.panelSize(for: scene.model))
                    _ = host.bitmapImageRepForCachingDisplay(in: host.bounds).map {
                        host.cacheDisplay(in: host.bounds, to: $0)
                    }
                    보관.append(host)
                }
            }
            return 보관
        }

        let 그린뒤 = physFootprintMB()
        print(String(format: "번호 %d · 시작 %.1f MB · View와 아이콘 올린 뒤 %.1f MB",
                     getpid(), 시작, 그린뒤))
        print("창은 띄우지 않았습니다. \(Int(seconds))초 머뭅니다 — footprint -p \(getpid())")
        fflush(stdout)

        Thread.sleep(forTimeInterval: seconds)

        print(String(format: "머문 뒤 %.1f MB", physFootprintMB()))
        _ = 붙잡기.count   // 재는 동안 놓지 않게 붙잡아 둔다
        return 0
    }

    /// 지금 프로세스의 phys_footprint(MB). `footprint` 명령이 보여 주는 것과 같은 값.
    static func physFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
