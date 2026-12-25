import AppKit
import ServiceManagement

/// 사용자가 메뉴에서 켜고 끄는 것들.
enum Settings {
    static let alwaysOnTopKey = "alwaysOnTop"

    /// 기본 켬.
    static func alwaysOnTop(_ defaults: UserDefaults) -> Bool {
        if defaults.object(forKey: alwaysOnTopKey) == nil { return true }
        return defaults.bool(forKey: alwaysOnTopKey)
    }

    static func setAlwaysOnTop(_ v: Bool, _ defaults: UserDefaults) {
        defaults.set(v, forKey: alwaysOnTopKey)
    }

    /// 로그인할 때 자동 실행. 기본 끔. 앱 묶음 안에서만 쓸 수 있다.
    static var launchAtLoginAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    static var launchAtLogin: Bool {
        guard launchAtLoginAvailable else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func setLaunchAtLogin(_ v: Bool) -> String? {
        guard launchAtLoginAvailable else { return "앱 묶음(.app)으로 켰을 때만 쓸 수 있습니다." }
        do {
            if v { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// Esc로 닫히는 창. AppKit은 취소 단추가 없는 창에서 Esc를 그냥 흘린다.
/// «다른 AI 추가»와 «배경 조절» 둘 다 Esc로 닫히게 이 판을 쓴다.
final class EscapableWindow: NSWindow {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// 같은 일을 하는 패널 판(배경 조절은 NSPanel이라야 초점을 덜 뺏는다).
final class EscapablePanel: NSPanel {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
