import Foundation

/// 어떤 항목을 보일지와 직접 추가한 항목. 이 맥에만 남는다.
///
/// 식별자는 내장이면 `Provider.rawValue`다. state.json도 같은 열쇠를 쓴다.
public struct ItemConfig: Sendable, Equatable {
    /// **한 번에 켤 수 있는 최대 개수.** 한도는 여기 한 곳에서만 정한다.
    /// 켜는 모든 길(메뉴 체크, 추가하고 켜기, 저장값 읽기)이 이 상수를 지난다.
    public static let maxEnabled = 4

    /// 켠 항목의 식별자. 순서는 여기서 보지 않고 `orderedItems`를 따른다.
    public var enabledIDs: Set<String>
    /// 직접 추가한 항목. 저장한 차례대로.
    public var custom: [UsageItem]

    public init(enabledIDs: Set<String> = [], custom: [UsageItem] = []) {
        self.enabledIDs = enabledIDs
        self.custom = custom
    }

    /// 처음 설치 때의 값. 내장 넷만 켠다.
    public static var initial: ItemConfig {
        ItemConfig(enabledIDs: Set(BuiltinItems.defaultEnabledIDs), custom: [])
    }

    /// 메뉴와 박스에 놓이는 차례: 내장 다섯 다음 직접 추가 순.
    public var orderedItems: [UsageItem] { BuiltinItems.all + custom }

    /// 켠 것만, 차례대로.
    public var enabledItems: [UsageItem] { orderedItems.filter { enabledIDs.contains($0.id) } }

    public func isEnabled(_ id: String) -> Bool { enabledIDs.contains(id) }

    /// 한도가 찼나. **박스에 실제로 보이는 것만 센다.**
    /// `enabledIDs`에는 목록에 없는 묵은 식별자가 남을 수 있어(지워진 항목,
    /// `customItems`를 해독하지 못한 판) 그것까지 세면 켠 것이 넷 미만인데도
    /// 아무것도 못 켜게 된다.
    public var isFull: Bool { enabledItems.count >= Self.maxEnabled }

    /// 지금 이 항목을 켤 수 있나. **켜진 것은 한도가 찼어도 언제나 끌 수 있다.**
    public func canEnable(_ id: String) -> Bool { isEnabled(id) || !isFull }

    /// 체크를 뒤집는다. 빈 선택도 그대로 둔다.
    /// 한도가 찬 채로 꺼진 항목을 켜려 하면 **아무것도 바꾸지 않는다**.
    /// - Returns: 바뀌었으면 참.
    @discardableResult
    public mutating func toggle(_ id: String) -> Bool {
        if enabledIDs.contains(id) { enabledIDs.remove(id); return true }
        guard !isFull else { return false }
        enabledIDs.insert(id)
        return true
    }

    /// 목록 끝에 더한다. 같은 식별자가 있으면 바꿔 끼운다.
    /// 한도가 차 있으면 **꺼진 채로** 넣는다(추가 자체는 된다).
    /// - Returns: 켠 채로 넣었으면 참.
    @discardableResult
    public mutating func add(_ item: UsageItem) -> Bool {
        if let i = custom.firstIndex(where: { $0.id == item.id }) { custom[i] = item }
        else { custom.append(item) }
        if enabledIDs.contains(item.id) { return true }   // 이미 켜진 것을 고쳐 끼운 경우
        guard !isFull else { return false }
        enabledIDs.insert(item.id)
        return true
    }

    /// 한도를 넘게 켜져 있으면 **메뉴 차례로 앞 `maxEnabled`개만** 남긴다.
    /// 나머지는 끄기만 하고 지우지 않는다(목록에는 그대로 남아 다시 켤 수 있다).
    /// - Returns: 끈 항목의 식별자(메뉴 차례).
    @discardableResult
    public mutating func trimToLimit() -> [String] {
        let 켠것 = enabledItems.map(\.id)
        guard 켠것.count > Self.maxEnabled else { return [] }
        let 끌것 = Array(켠것.dropFirst(Self.maxEnabled))
        enabledIDs.subtract(끌것)
        return 끌것
    }

    /// 목록에 없는 식별자를 켠 목록에서 걷어 낸다(지워진 항목, 해독하지 못한
    /// `customItems`가 남긴 것). 한도를 세는 기준이 흐려지지 않게 **개수와
    /// 상관없이 늘 먼저** 한다.
    /// - Returns: 걷어 낸 식별자.
    @discardableResult
    public mutating func pruneUnknown() -> [String] {
        let 아는것 = Set(orderedItems.map(\.id))
        let 묵은것 = enabledIDs.subtracting(아는것)
        guard !묵은것.isEmpty else { return [] }
        enabledIDs.subtract(묵은것)
        return 묵은것.sorted()
    }

    /// 직접 추가한 항목을 지운다. 내장은 지울 수 없다.
    @discardableResult
    public mutating func remove(id: String) -> Bool {
        guard custom.contains(where: { $0.id == id }) else { return false }
        custom.removeAll { $0.id == id }
        enabledIDs.remove(id)
        return true
    }

    /// 이미 쓰는 이름인지. 대소문자와 유니코드 정규화 차이는 무시한다.
    public func hasName(_ name: String, excluding id: String? = nil) -> Bool {
        let key = ItemConfig.nameKey(name)
        return orderedItems.contains { $0.id != id && ItemConfig.nameKey($0.name) == key }
    }

    /// 이름 비교용 열쇠.
    public static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }

    /// 메뉴 «박스에 표시» 줄 하나의 상태. 창을 띄우지 않고도 메뉴에 무엇이 보이는지
    /// 시험할 수 있게 떼어 놓았다. 메뉴는 이 값 그대로 그린다.
    public struct MenuLine: Sendable, Equatable {
        public let item: UsageItem
        /// 체크 표시.
        public let isOn: Bool
        /// 누를 수 있나. 한도가 차면 꺼진 줄은 흐려지고 눌리지 않는다.
        public let isEnabled: Bool

        public var id: String { item.id }
        public var name: String { item.name }
    }

    /// 메뉴 머리글.
    public static var menuTitle: String { "박스에 표시 (최대 \(maxEnabled)개)" }

    /// 메뉴에 그릴 줄들. 차례는 `orderedItems`와 같다.
    public var menuLines: [MenuLine] {
        orderedItems.map {
            MenuLine(item: $0, isOn: isEnabled($0.id), isEnabled: canEnable($0.id))
        }
    }

    /// 겹치지 않는 새 식별자. 내장 이름과 부딪히지 않게 앞에 표시를 붙인다.
    public func newCustomID() -> String { "custom.\(UUID().uuidString)" }
}

/// 설정을 UserDefaults에 넣고 뺀다. 시험에서는 따로 만든 UserDefaults를 준다.
public struct ItemConfigStore {
    /// 기본값을 한 번이라도 적용했는지.
    static let configuredKey = "itemsConfigured"
    static let enabledKey = "enabledItemIDs"
    static let customKey = "customItems"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 읽는다. 아직 한 번도 정한 적이 없으면 기본값을 적용하고 그대로 적어 둔다.
    public func load() -> ItemConfig {
        let (config, 적어야함) = read()
        if 적어야함 { save(config) }
        return config
    }

    /// `load`와 같은 값을 주되 **아무것도 적지 않는다**. 한 번 조회하고 끝나는 명령줄에서 쓴다.
    public func peek() -> ItemConfig { read().config }

    /// - Returns: 읽은 설정과, 그 결과를 다시 적어 둬야 하는지.
    private func read() -> (config: ItemConfig, needsSave: Bool) {
        let 원본 = defaults.data(forKey: Self.customKey)
        let 해독 = 원본.flatMap { try? JSONDecoder().decode([UsageItem].self, from: $0) }
        // 적혀 있는데 해독하지 못했다. 이번 판에서는 직접 추가한 항목 없이 돌되
        // **아무것도 적지 않는다**: 적으면 읽지 못한 원본을 빈 값으로 덮어쓴다.
        let 깨짐 = 원본 != nil && 해독 == nil
        let custom = 해독 ?? []

        guard defaults.bool(forKey: Self.configuredKey) else {
            var fresh = ItemConfig.initial
            fresh.custom = custom
            return (fresh, !깨짐)
        }
        // 빈 선택도 저장한 값이므로 «없음»과 «빈 배열»을 가른다.
        let enabled = (defaults.array(forKey: Self.enabledKey) as? [String]) ?? []
        var config = ItemConfig(enabledIDs: Set(enabled), custom: custom)
        // 목록에 없는 식별자를 먼저 걷어 낸다. 그래야 한도를 켠 것만으로 센다.
        let 묵은것 = config.pruneUnknown()
        // 한도보다 많이 켜진 저장값(설정 파일을 손으로 고친 것 등)은 앞 넷만 켠다. 보이는 것과
        // 저장된 것이 어긋나지 않게 줄인 결과를 바로 적어 둔다.
        let 줄인것 = config.trimToLimit()
        return (config, !깨짐 && !(묵은것.isEmpty && 줄인것.isEmpty))
    }

    public func save(_ config: ItemConfig) {
        defaults.set(true, forKey: Self.configuredKey)
        // 저장은 보이는 차례대로 해 둔다(사람이 읽기 좋게).
        let ordered = config.orderedItems.map(\.id).filter { config.enabledIDs.contains($0) }
        defaults.set(ordered, forKey: Self.enabledKey)
        if let data = try? JSONEncoder().encode(config.custom) {
            defaults.set(data, forKey: Self.customKey)
        }
    }
}
