import Foundation

/// 메모리에만 두는 설정. `UserDefaults(suiteName:)`은 지워도 `~/Library/Preferences`에
/// 빈 파일을 남기므로, 시험에서는 이것을 쓴다.
///
/// 적을 때 실제 설정 파일과 같은 형식(property list)을 한 번 거친다. 그래서 진짜 설정에
/// 적을 수 없는 값은 여기서도 적을 수 없고, 숫자와 참거짓의 구분도 그대로 남는다.
public final class MemoryDefaults: UserDefaults {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    public convenience init() { self.init(suiteName: nil)! }

    override public func object(forKey key: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    override public func set(_ value: Any?, forKey key: String) {
        let stored = value.map { v -> Any in
            let data = try! PropertyListSerialization.data(fromPropertyList: [v], format: .binary, options: 0)
            return (try! PropertyListSerialization.propertyList(from: data, format: nil) as! [Any])[0]
        }
        lock.lock(); defer { lock.unlock() }
        values[key] = stored
    }

    override public func set(_ value: Int, forKey key: String) { set(value as Any?, forKey: key) }
    override public func set(_ value: Double, forKey key: String) { set(value as Any?, forKey: key) }
    override public func set(_ value: Bool, forKey key: String) { set(value as Any?, forKey: key) }
    override public func removeObject(forKey key: String) { set(nil as Any?, forKey: key) }

    override public func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? false }
    override public func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override public func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override public func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override public func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
}
