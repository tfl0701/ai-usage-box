import TestSupport
import XCTest
@testable import UsageBoxCore

/// 한 번에 켤 수 있는 수를 넷으로 묶어 둔 자리(ItemConfig.maxEnabled)를 지키는지 본다.
/// 켜는 길은 셋뿐이다: 메뉴 체크(toggle), 다른 AI 추가(add), 저장값 읽기(load).
final class LimitTests: XCTestCase {

    private func 임시설정() -> UserDefaults { MemoryDefaults() }

    /// 내장 다섯 가운데 기본으로 켜지는 넷 말고 남은 하나.
    private var 꺼진내장: String { Provider.antigravity.rawValue }

    private func 손님(_ 이름: String) -> UsageItem {
        UsageItem(id: "custom.\(이름)", name: 이름, letter: String(이름.prefix(1)),
                  probe: CustomProbe(executable: "/bin/echo", arguments: [],
                                     weeklyPercentPath: "used"))
    }

    // MARK: - 상수

    func test한도는넷이다() {
        XCTAssertEqual(ItemConfig.maxEnabled, 4)
        XCTAssertEqual(ItemConfig.menuTitle, "박스에 표시 (최대 4개)")
    }

    // MARK: - 메뉴 체크

    func test한도가차면꺼진항목은켜지지않는다() {
        var config = ItemConfig.initial            // 넷이 켜진 상태
        XCTAssertEqual(config.enabledIDs.count, 4)
        XCTAssertTrue(config.isFull)

        XCTAssertFalse(config.toggle(꺼진내장), "한도가 찼으면 바뀌지 않았다고 알려야 한다")
        XCTAssertFalse(config.isEnabled(꺼진내장))
        XCTAssertEqual(config.enabledIDs.count, 4, "다섯 개가 되면 안 된다")
    }

    func test켠것은한도가차도언제나끌수있다() {
        var config = ItemConfig.initial
        XCTAssertTrue(config.canEnable("claude"), "켜진 것은 늘 누를 수 있다")
        XCTAssertTrue(config.toggle("claude"))
        XCTAssertFalse(config.isEnabled("claude"))

        // 하나가 비었으니 이제 꺼진 것도 켤 수 있다.
        XCTAssertFalse(config.isFull)
        XCTAssertTrue(config.toggle(꺼진내장))
        XCTAssertTrue(config.isEnabled(꺼진내장))
    }

    func test메뉴줄은한도에따라누를수있고없다() {
        // 넷이 켜진 상태: 켠 넷은 누를 수 있고, 꺼진 것은 흐리다.
        let 가득 = ItemConfig.initial
        for line in 가득.menuLines {
            XCTAssertEqual(line.isEnabled, line.isOn,
                           "\(line.name): 한도가 차면 켠 것만 누를 수 있다")
        }
        XCTAssertEqual(가득.menuLines.filter(\.isOn).count, 4)

        // 셋만 켜면 다섯 줄 모두 누를 수 있다.
        var 여유 = ItemConfig.initial
        여유.toggle("grok")
        XCTAssertTrue(여유.menuLines.allSatisfy(\.isEnabled), "자리가 남으면 모두 누를 수 있다")
        XCTAssertEqual(여유.menuLines.map(\.id), 여유.orderedItems.map(\.id), "차례는 목록과 같다")
    }

    // MARK: - 다른 AI 추가

    func test한도가차있으면추가는되되꺼진채로들어간다() {
        var config = ItemConfig.initial
        let 새것 = 손님("나래")
        XCTAssertFalse(config.add(새것), "켜지 못했다고 알려야 한다")
        XCTAssertTrue(config.custom.contains { $0.id == 새것.id }, "목록에는 들어가야 한다")
        XCTAssertFalse(config.isEnabled(새것.id))
        XCTAssertEqual(config.enabledIDs.count, 4)
    }

    func test자리가남으면추가하면서켠다() {
        var config = ItemConfig.initial
        config.toggle("grok")                       // 셋
        let 새것 = 손님("솔")
        XCTAssertTrue(config.add(새것))
        XCTAssertTrue(config.isEnabled(새것.id))
        XCTAssertEqual(config.enabledItems.count, 4)
    }

    // MARK: - 저장값 읽기

    func test저장값에다섯이상켜져있으면앞넷만켠다() {
        let d = 임시설정()
        let store = ItemConfigStore(defaults: d)

        // 한도를 넘게 켜진 설정을 일부러 적어 둔다: 내장 다섯 + 직접 추가 하나.
        var 옛것 = ItemConfig.initial
        옛것.custom = [손님("별")]
        옛것.enabledIDs = Set(옛것.orderedItems.map(\.id))   // 여섯 모두 켬
        XCTAssertEqual(옛것.enabledIDs.count, 6)
        store.save(옛것)

        let 읽은것 = store.load()
        XCTAssertEqual(읽은것.enabledItems.map(\.id), ["gemini", "claude", "codex", "grok"],
                       "메뉴 차례로 앞 넷만 켜야 한다")
        XCTAssertEqual(읽은것.orderedItems.count, 6, "나머지는 꺼지기만 하고 목록에 남는다")
        XCTAssertTrue(읽은것.custom.contains { $0.name == "별" })

        // 줄인 결과를 바로 적어 둬서 다음에 읽어도 같다.
        let 다시 = store.load()
        XCTAssertEqual(다시.enabledIDs, 읽은것.enabledIDs)
    }

    // MARK: - 목록에 없는 묵은 식별자

    /// 묵은 식별자가 한도를 먹어 버리면 켠 것이 하나도 없는데도 못 켠다.
    func test묵은식별자는한도를먹지않는다() {
        var config = ItemConfig(enabledIDs: ["custom.사라짐1", "custom.사라짐2",
                                             "custom.사라짐3", "custom.사라짐4"])
        XCTAssertTrue(config.enabledItems.isEmpty, "박스에 보이는 것은 없다")
        XCTAssertFalse(config.isFull, "보이지도 않는 넷으로 한도가 차면 안 된다")
        XCTAssertTrue(config.canEnable("claude"))
        XCTAssertTrue(config.toggle("claude"))
        XCTAssertEqual(config.enabledItems.map(\.id), ["claude"])
    }

    func test묵은식별자가섞여도남은자리만큼켤수있다() {
        var config = ItemConfig(enabledIDs: ["gemini", "claude", "codex", "custom.사라짐"])
        XCTAssertEqual(config.enabledItems.count, 3)
        XCTAssertFalse(config.isFull, "실제로 켠 것은 셋이다")
        XCTAssertTrue(config.toggle("grok"))
        XCTAssertEqual(config.enabledItems.map(\.id), ["gemini", "claude", "codex", "grok"])
        XCTAssertTrue(config.isFull)
    }

    func test읽을때묵은식별자를걷어낸다() {
        let d = 임시설정()
        d.set(true, forKey: ItemConfigStore.configuredKey)
        d.set(["gemini", "custom.사라짐"], forKey: ItemConfigStore.enabledKey)

        let config = ItemConfigStore(defaults: d).load()
        XCTAssertEqual(config.enabledIDs, ["gemini"], "목록에 없는 것은 켠 목록에서 빠진다")
        XCTAssertEqual(d.array(forKey: ItemConfigStore.enabledKey) as? [String], ["gemini"],
                       "걷어 낸 결과를 적어 둔다")
    }

    /// 해독하지 못한 `customItems` 원본을 빈 값으로 덮어쓰면 사용자가 추가한 AI가 사라진다.
    func test해독못한customItems원본은그대로둔다() {
        let d = 임시설정()
        let 망가진것 = Data("{ 이건 JSON이 아니다".utf8)
        d.set(true, forKey: ItemConfigStore.configuredKey)
        d.set(["gemini", "claude", "codex", "grok", "custom.별"],
              forKey: ItemConfigStore.enabledKey)
        d.set(망가진것, forKey: ItemConfigStore.customKey)

        let config = ItemConfigStore(defaults: d).load()
        XCTAssertTrue(config.custom.isEmpty, "이번 판에서는 직접 추가한 항목 없이 돈다")
        XCTAssertEqual(config.enabledItems.map(\.id), ["gemini", "claude", "codex", "grok"])
        XCTAssertEqual(d.data(forKey: ItemConfigStore.customKey), 망가진것,
                       "읽지 못한 원본을 덮어쓰면 안 된다")
        XCTAssertEqual(d.array(forKey: ItemConfigStore.enabledKey) as? [String],
                       ["gemini", "claude", "codex", "grok", "custom.별"],
                       "원본을 고칠 수 있게 켠 목록도 건드리지 않는다")
    }

    func test한도안이면저장값을그대로읽는다() {
        let d = 임시설정()
        let store = ItemConfigStore(defaults: d)
        var config = store.load()
        config.enabledIDs = ["claude", "codex"]
        store.save(config)

        XCTAssertEqual(store.load().enabledItems.map(\.id), ["claude", "codex"])
    }
}
