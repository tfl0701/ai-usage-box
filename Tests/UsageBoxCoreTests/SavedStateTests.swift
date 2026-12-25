import TestSupport
import XCTest
@testable import UsageBoxCore

/// 앱을 다시 켜거나 새로 만들어도 저장해 둔 것이 그대로 이어지는지.
/// 마지막 값(state.json), 켠 항목, 사용자가 옮겨 둔 자리를 잃지 않아야 한다.
final class SavedStateTests: XCTestCase {

    /// 저장된 state.json의 모양. 네 항목이 Provider.rawValue 열쇠로 들어 있다.
    /// 비율과 시각은 지어낸 값이다.
    private let 저장파일 = """
    {
      "providers" : {
        "claude" : {
          "lastSuccessAt" : "2026-03-14T10:17:22Z",
          "readings" : [
            { "usedPercent" : 36, "window" : "weekly", "resetsAt" : "2026-03-19T07:00:00Z" }
          ]
        },
        "codex" : {
          "lastSuccessAt" : "2026-03-14T10:17:22Z",
          "readings" : [
            { "usedPercent" : 52, "window" : "weekly", "resetsAt" : "2026-03-16T10:34:12Z" }
          ]
        },
        "gemini" : {
          "lastSuccessAt" : "2026-03-14T10:17:22Z",
          "readings" : [
            { "usedPercent" : 23.62, "window" : "weekly", "resetsAt" : "2026-03-20T05:42:16Z" },
            { "usedPercent" : 41.08, "window" : "fiveHour", "resetsAt" : "2026-03-14T13:05:50Z" }
          ]
        },
        "grok" : {
          "lastSuccessAt" : "2026-03-14T10:17:22Z",
          "readings" : [
            { "usedPercent" : 61.5, "window" : "weekly", "resetsAt" : "2026-03-17T21:15:40Z" }
          ]
        }
      }
    }
    """

    private func 임시파일() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-saved-\(UUID().uuidString).json")
        try 저장파일.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func 임시설정() -> UserDefaults { MemoryDefaults() }

    // MARK: - 저장해 둔 값

    func test저장된state파일의네값을그대로읽는다() throws {
        let url = try 임시파일()
        defer { try? FileManager.default.removeItem(at: url) }

        let state = UsageStore(url: url).load()
        XCTAssertEqual(state["claude"].readings.first?.usedPercent, 36)
        XCTAssertEqual(state["codex"].readings.first?.usedPercent, 52)
        XCTAssertEqual(state["grok"].readings.first?.usedPercent, 61.5)
        XCTAssertEqual(state["gemini"].readings.count, 2)
        XCTAssertEqual(state["gemini"].readings.first?.usedPercent ?? 0, 23.62, accuracy: 0.0001)
        XCTAssertNil(state["claude"].lastFailure)
    }

    func test저장파일로시작하면네칸이값을그대로보인다() async throws {
        let url = try 임시파일()
        defer { try? FileManager.default.removeItem(at: url) }

        // 아직 한 번도 설정한 적 없는 UserDefaults → 기본 넷이 켜진다.
        let config = ItemConfigStore(defaults: 임시설정()).load()
        let engine = UsageEngine(config: config, store: UsageStore(url: url), makeJobs: { _ in [] })

        let model = await engine.currentModel(now: Date(timeIntervalSince1970: 1_773_483_900))
        XCTAssertEqual(model.rows.map(\.id), ["gemini", "claude", "codex", "grok"])
        XCTAssertEqual(model.rows.first { $0.id == "claude" }?.weekly?.usedPercent, 36)
        XCTAssertEqual(model.rows.first { $0.id == "gemini" }?.fiveHour?.usedPercent ?? 0, 41.08, accuracy: 0.0001)
        XCTAssertTrue(model.rows.allSatisfy { !$0.hasNoValue }, "네 칸 모두 저장값이 있어야 한다")
    }

    // MARK: - 켠 항목 설정

    func test설정이없으면기본넷만켜고안티그래비티는끈다() {
        let d = 임시설정()
        let config = ItemConfigStore(defaults: d).load()
        XCTAssertEqual(config.enabledItems.map(\.id), ["gemini", "claude", "codex", "grok"])
        XCTAssertFalse(config.isEnabled(Provider.antigravity.rawValue))
        // 한 번 읽으면 그대로 적어 둬 두 번 적용하지 않는다.
        XCTAssertTrue(d.bool(forKey: ItemConfigStore.configuredKey))
    }

    func test빈선택도저장한값으로본다() {
        let d = 임시설정()
        let store = ItemConfigStore(defaults: d)
        var config = store.load()
        config.enabledIDs = []
        store.save(config)

        let back = store.load()
        XCTAssertTrue(back.enabledItems.isEmpty, "모두 끈 상태가 기본값으로 되돌아가면 안 된다")
    }

    func test직접추가한항목은저장한차례대로뒤에붙는다() {
        let d = 임시설정()
        let store = ItemConfigStore(defaults: d)
        var config = store.load()
        config.add(UsageItem(id: "custom.1", name: "나래", letter: "나",
                             probe: CustomProbe(executable: "narae", arguments: ["usage"],
                                                weeklyPercentPath: "week.used")))
        config.add(UsageItem(id: "custom.2", name: "솔", letter: "솔",
                             probe: CustomProbe(executable: "sol", arguments: [],
                                                weeklyPercentPath: "used")))
        store.save(config)

        let back = store.load()
        // 차례는 내장 다섯 다음 저장한 순이다. 켜진 넷이 이미 차 있어 둘 다 꺼진 채 붙는다.
        XCTAssertEqual(back.orderedItems.suffix(2).map(\.id), ["custom.1", "custom.2"])
        XCTAssertFalse(back.isEnabled("custom.1"))
        XCTAssertFalse(back.isEnabled("custom.2"))
        XCTAssertEqual(back.custom.first?.probe?.executable, "narae")

        // 자리를 비우고 켜면 켠 목록에서도 뒤에 붙는다.
        var 켜기 = back
        켜기.toggle("codex")
        켜기.toggle("grok")
        XCTAssertTrue(켜기.toggle("custom.1"))
        XCTAssertTrue(켜기.toggle("custom.2"))
        store.save(켜기)
        XCTAssertEqual(store.load().enabledItems.map(\.id),
                       ["gemini", "claude", "custom.1", "custom.2"])
    }

    func test기본다섯은지울수없고직접추가만지워진다() {
        var config = ItemConfig.initial
        config.add(UsageItem(id: "custom.1", name: "나래", letter: "나"))
        XCTAssertFalse(config.remove(id: "gemini"), "내장은 지울 수 없다")
        XCTAssertFalse(config.remove(id: Provider.antigravity.rawValue))
        XCTAssertTrue(config.remove(id: "custom.1"))
        XCTAssertFalse(config.isEnabled("custom.1"))
        XCTAssertTrue(config.custom.isEmpty)
    }

    func test지운항목의보관값도버린다() async throws {
        let url = try 임시파일()
        defer { try? FileManager.default.removeItem(at: url) }

        var config = ItemConfig.initial
        let 나래 = UsageItem(id: "custom.1", name: "나래", letter: "나")
        config.add(나래)
        let store = UsageStore(url: url)
        let engine = UsageEngine(config: config, store: store, makeJobs: { _ in [] })
        await engine.seed(id: "custom.1",
                          readings: [LimitReading(window: .weekly, usedPercent: 32, resetsAt: nil)])
        XCTAssertEqual(store.load()["custom.1"].readings.first?.usedPercent, 32)

        config.remove(id: "custom.1")
        await engine.apply(config: config)
        XCTAssertTrue(store.load()["custom.1"].readings.isEmpty, "지운 항목의 값은 남으면 안 된다")
        // 내장 넷의 값은 그대로 있어야 한다.
        XCTAssertEqual(store.load()["claude"].readings.first?.usedPercent, 36)
    }

    func test같은이름은다시쓸수없다() {
        var config = ItemConfig.initial
        config.add(UsageItem(id: "custom.1", name: "나래", letter: "나"))
        XCTAssertTrue(config.hasName("나래"))
        XCTAssertTrue(config.hasName(" 나래 "), "앞뒤 공백은 무시한다")
        XCTAssertTrue(config.hasName("제미나이"), "내장 이름과도 겹치면 안 된다")
        XCTAssertFalse(config.hasName("나래", excluding: "custom.1"), "자기 자신은 뺀다")
        XCTAssertFalse(config.hasName("별"))
    }

    // MARK: - 자리

    func test옮겨둔자리는칸수가바뀌어도이어진다() {
        // 오른쪽 아래 가까이에 옮겨 둔 네 칸 박스의 좌상단.
        let 옛자리 = CGPoint(x: 1250, y: 700)
        let work = CGSize(width: 1600, height: 900)
        let 네칸 = CGSize(width: 280, height: 38)

        // 칸 수가 그대로면 자리도 그대로다.
        XCTAssertEqual(BoxGeometry.clamp(topLeft: 옛자리, size: 네칸, workArea: work), 옛자리)

        // 안티그래비티를 켜 다섯 칸이 되어도 오른쪽 가장자리까지의 거리를 지킨다.
        let 다섯칸 = CGSize(width: BoxGeometry.rowWidth(slots: 5), height: 38)
        let moved = BoxGeometry.preservedTopLeft(
            oldTopLeft: 옛자리, oldSize: 네칸, newSize: 다섯칸, workArea: work
        )
        XCTAssertEqual(work.width - (moved.x + 다섯칸.width), work.width - (옛자리.x + 네칸.width))
        XCTAssertEqual(moved.y, 옛자리.y, "위쪽 위치는 그대로다")
    }
}
