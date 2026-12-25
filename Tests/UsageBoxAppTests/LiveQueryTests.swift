import TestSupport
import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// `--print`와 `--snapshot … --live`는 앱에서 켜 둔 AI만 조회한다. 진짜 명령은 돌리지 않는다.
final class LiveQueryTests: XCTestCase {

    private struct Stub: UsageJob {
        let itemIDs: [String]
        func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
            Dictionary(uniqueKeysWithValues: itemIDs.map {
                ($0, .ok([LimitReading(window: .weekly, usedPercent: 27, resetsAt: nil)]))
            })
        }
        func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
            run(now: now, timeout: timeout)
        }
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String] = []
        var ids: [String] { lock.lock(); defer { lock.unlock() }; return value }
        func add(_ more: [String]) { lock.lock(); value += more; lock.unlock() }
    }

    private func 임시설정() -> UserDefaults { MemoryDefaults() }

    private func 조회(_ d: UserDefaults) -> (asked: [String], model: BoxModel) {
        let asked = Asked()
        let model = LiveQuery.model(defaults: d) { items in
            asked.add(items.map(\.id))
            return [Stub(itemIDs: items.map(\.id))]
        }
        return (asked.ids, model)
    }

    func test켜둔AI만조회한다() {
        let d = 임시설정()
        var config = ItemConfig(enabledIDs: ["codex"])
        config.add(UsageItem(id: "custom.1", name: "나래", letter: "나",
                             probe: CustomProbe(executable: "narae", arguments: [], weeklyPercentPath: "used")))
        ItemConfigStore(defaults: d).save(config)

        let r = 조회(d)
        XCTAssertEqual(r.asked, ["codex", "custom.1"], "끈 AI의 명령은 돌리지 않는다")
        XCTAssertEqual(r.model.rows.map(\.id), ["codex", "custom.1"])
    }

    func test설정이없으면기본넷을보고아무것도적지않는다() {
        let d = 임시설정()
        XCTAssertEqual(조회(d).asked, ["gemini", "claude", "codex", "grok"])
        for key in [ItemConfigStore.configuredKey, ItemConfigStore.enabledKey, ItemConfigStore.customKey] {
            XCTAssertNil(d.object(forKey: key), "한 번 조회로 설정을 만들면 안 된다: \(key)")
        }
    }

    func test모두꺼져있으면조회하지않고켜는곳을알린다() {
        let d = 임시설정()
        ItemConfigStore(defaults: d).save(ItemConfig(enabledIDs: []))
        let r = 조회(d)
        XCTAssertEqual(r.asked, [])
        XCTAssertTrue(r.model.isEmpty)
        XCTAssertEqual(PrintCommand.text(for: r.model), PrintCommand.allOffNotice)
    }

    /// 한도를 넘은 저장값은 앱과 같은 넷만 보되, 고쳐 적지는 않는다.
    func test읽기만하고저장값을고치지않는다() {
        let d = 임시설정()
        let 다섯 = Provider.displayOrder.map(\.rawValue)
        d.set(true, forKey: ItemConfigStore.configuredKey)
        d.set(다섯, forKey: ItemConfigStore.enabledKey)
        XCTAssertEqual(조회(d).asked, ["gemini", "claude", "codex", "grok"])
        XCTAssertEqual(d.stringArray(forKey: ItemConfigStore.enabledKey), 다섯)
    }

    func test긴이름을자르지않는다() {
        let row = ItemRow(item: UsageItem(id: "custom.1", name: "이름이아주긴인공지능도구", letter: "이"),
                          weekly: LimitReading(window: .weekly, usedPercent: 27, resetsAt: nil))
        XCTAssertTrue(PrintCommand.text(for: BoxModel(rows: [row])).hasPrefix("이름이아주긴인공지능도구 주간 27%"))
    }
}
