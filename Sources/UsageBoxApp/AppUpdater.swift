import AppKit
import UsageBoxCore

@MainActor
final class AppUpdater {
    static let interval: TimeInterval = 6 * 60 * 60
    static let retryInterval: TimeInterval = 30 * 60

    typealias Fetch = @Sendable (URL) async throws -> Data

    let version: AppVersion?
    private let installer: AppInstaller?
    private let defaults: UserDefaults
    private let isIdle: () -> Bool
    private let fetch: Fetch
    private var nextCheck = Date.distantPast
    private var isWorking = false

    init(defaults: UserDefaults, bundle: Bundle = .main, fetch: @escaping Fetch = { try await AppUpdater.download($0) }, isIdle: @escaping () -> Bool) {
        self.defaults = defaults
        self.fetch = fetch
        self.isIdle = isIdle
        version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
        if version != nil, let id = bundle.bundleIdentifier, AppInstaller.canReplace(bundle.bundleURL) {
            installer = AppInstaller(app: bundle.bundleURL, bundleID: id)
        } else {
            installer = nil
        }
    }

    var isAvailable: Bool { installer != nil }

    var menuTitle: String { version.map { "자동 업데이트 (지금 \($0))" } ?? "자동 업데이트" }

    func checkIfDue(now: Date = Date()) {
        guard let installer, let version, Settings.autoUpdate(defaults), !isWorking, now >= nextCheck, isIdle() else { return }
        isWorking = true
        Task {
            nextCheck = Date().addingTimeInterval(await update(installer, from: version))
            isWorking = false
        }
    }

    func checkNow() {
        nextCheck = .distantPast
        checkIfDue()
    }

    private func update(_ installer: AppInstaller, from version: AppVersion) async -> TimeInterval {
        do {
            guard let release = AppRelease(answer: try await fetch(AppRelease.latestURL)) else { return Self.interval }
            guard release.version > version else { return Self.interval }
            let archive = try await fetch(release.archiveURL)
            let prepared = try await Task.detached(priority: .utility) {
                try installer.prepare(release, archive: archive)
            }.value
            guard isIdle(), Settings.autoUpdate(defaults) else {
                prepared.discard()
                return Self.retryInterval
            }
            let launchesAtLogin = Settings.launchAtLogin
            try installer.replace(with: prepared)
            if launchesAtLogin { Settings.rememberLaunchAtLogin(defaults) }
            try installer.relaunch()
            NSApp.terminate(nil)
            return Self.interval
        } catch {
            NSLog("자동 업데이트 실패: %@", String(describing: error))
            return error is AppInstallProblem ? Self.interval : Self.retryInterval
        }
    }

    nonisolated static func download(_ url: URL) async throws -> Data {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 30
        settings.timeoutIntervalForResource = 300
        settings.httpAdditionalHeaders = ["User-Agent": "ai-usage-box"]
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
