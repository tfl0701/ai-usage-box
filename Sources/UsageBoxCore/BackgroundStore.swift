import Foundation

/// 배경 조절 값을 이 맥의 기본 설정에 정수 백분율로 둔다.
/// 열쇠는 `boxTransparency`·`boxBrightness`다.
public struct BackgroundStore {
    public static let transparencyKey = "boxTransparency"
    public static let brightnessKey = "boxBrightness"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 읽는다. 누락·비정수·범위나 단계가 틀린 **항목만** 기본값으로 바꾼다.
    public func load() -> BackgroundSettings {
        BackgroundSettings.sanitized(
            transparency: integer(forKey: Self.transparencyKey),
            brightness: integer(forKey: Self.brightnessKey)
        )
    }

    public func save(_ s: BackgroundSettings) {
        defaults.set(s.transparency, forKey: Self.transparencyKey)
        defaults.set(s.brightness, forKey: Self.brightnessKey)
    }

    /// 정수로 저장된 값만 받는다. 없거나 숫자가 아니거나 소수면 nil.
    private func integer(forKey key: String) -> Int? {
        guard let any = defaults.object(forKey: key) else { return nil }
        if let n = any as? NSNumber {
            // 참거짓과 소수는 받지 않는다.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            guard d == d.rounded(), d.magnitude < Double(Int.max) else { return nil }
            return Int(d)
        }
        if let s = any as? String, let n = Int(s) { return n }
        return nil
    }
}
