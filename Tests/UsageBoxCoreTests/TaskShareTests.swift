import Foundation
import SQLite3
import XCTest
@testable import UsageBoxCore

/// 순위와 비중의 셈. 이름과 수는 모두 지어낸 것이다.
final class TaskShareRankingTests: XCTestCase {

    private func rows(_ amounts: [(String, Double)], last: [String: Double] = [:]) -> [TaskShareRow] {
        TaskShareRanking.state(for: amounts.map {
            TaskAmount(key: $0.0, name: $0.0, amount: $0.1, lastUsed: last[$0.0] ?? 0)
        }).rows
    }

    func test많이쓴차례로보인다() {
        XCTAssertEqual(rows([("나", 20), ("가", 70), ("다", 10)]), [
            TaskShareRow(name: "가", percent: 70), TaskShareRow(name: "나", percent: 20),
            TaskShareRow(name: "다", percent: 10),
        ])
    }

    func test양이같으면최근에쓴것이먼저다() {
        XCTAssertEqual(rows([("옛것", 5), ("새것", 5)], last: ["옛것": 1, "새것": 2]).map(\.name), ["새것", "옛것"])
    }

    func test넷까지는그대로다섯부터는기타로묶는다() {
        XCTAssertEqual(rows([("가", 4), ("나", 3), ("다", 2), ("라", 1)]).map(\.name), ["가", "나", "다", "라"])
        let five = rows([("가", 30), ("나", 20), ("다", 10), ("라", 20.5), ("마", 9.5), ("바", 10)])
        XCTAssertEqual(five.map(\.name), ["가", "라", "나", "기타 3개"])
        XCTAssertEqual(five.last?.percent, 29, "기타는 3위보다 커도 마지막이다")
    }

    func test합은늘100이고조금이라도쓴것은1아래로내려가지않는다() {
        XCTAssertEqual(TaskShareRanking.wholePercents([1, 1, 1]), [34, 33, 33])
        XCTAssertEqual(TaskShareRanking.wholePercents([1_000_000, 1, 1]), [98, 1, 1])
        XCTAssertEqual(TaskShareRanking.wholePercents([7]), [100])
        var random = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let amounts = (0..<Int.random(in: 1...4, using: &random))
                .map { _ in pow(10, Double.random(in: -3...9, using: &random)) }.sorted(by: >)
            let percents = TaskShareRanking.wholePercents(amounts)
            XCTAssertEqual(percents.reduce(0, +), 100, "\(amounts)")
            XCTAssertGreaterThanOrEqual(percents.min()!, 1, "\(amounts)")
            XCTAssertEqual(percents, percents.sorted(by: >), "\(amounts)")
        }
    }

    /// 유한하지 않은 값이 섞여도 멈추지 않고, 나머지의 비중을 낸다.
    func test유한하지않은값에도멈추지않는다() {
        for bad in [Double.infinity, -.infinity, .nan] {
            XCTAssertEqual(TaskShareRanking.wholePercents([bad]), [0])
            XCTAssertEqual(TaskShareRanking.state(for: [TaskAmount(key: "a", name: "a", amount: bad, lastUsed: 1)]), .empty)
            XCTAssertEqual(rows([("가", 3), ("나쁨", bad), ("나", 1)]).map(\.percent), [75, 25])
        }
        let huge = Double.greatestFiniteMagnitude
        XCTAssertEqual(TaskShareRanking.wholePercents([huge, huge]), [50, 50])
        XCTAssertEqual(rows([("가", huge), ("나", huge), ("다", huge), ("라", huge), ("마", huge)]).reduce(0) { $0 + $1.percent }, 100)
    }

    func test겹친이름만갈라질때까지윗폴더를붙인다() {
        func names(_ tasks: [(name: String, folder: String?)]) -> [String] {
            TaskShareRanking.distinctNames(tasks.map {
                TaskAmount(key: $0.folder ?? $0.name, name: $0.name, amount: 1, lastUsed: 0, folder: $0.folder)
            })
        }
        XCTAssertEqual(names([("앱", "/봄/앱"), ("웹", "/봄/웹")]), ["앱", "웹"])
        XCTAssertEqual(names([("앱", "/봄/일/앱"), ("앱", "/여름/일/앱/")]), ["앱 · 봄/일", "앱 · 여름/일"])
        XCTAssertEqual(names([("앱", "/앱"), ("앱", "/봄/앱")]), ["앱", "앱 · 봄"])
        XCTAssertEqual(names([("앱", "/봄/앱"), ("앱", "/봄/앱")]), ["앱", "앱"], "같은 폴더의 두 작업은 갈리지 않는다")
        XCTAssertEqual(names([("앱", nil), ("앱", "/봄/앱")]), ["앱", "앱"], "제목은 건드리지 않는다")
        // 기타로 묶여 보이지 않는 것과는 겹쳐도 붙이지 않는다.
        let five = [40, 30, 20, 5, 4].enumerated().map { i, amount in
            TaskAmount(key: "\(i)", name: i == 4 ? "앱0" : "앱\(i)", amount: Double(amount), lastUsed: 0, folder: "/\(i)/앱")
        }
        XCTAssertEqual(TaskShareRanking.state(for: five).rows.map(\.name), ["앱0", "앱1", "앱2", "기타 2개"])
    }

    func test쓴것이없으면기록없음이다() {
        XCTAssertEqual(TaskShareRanking.state(for: []), .empty)
        XCTAssertEqual(TaskShareRanking.state(for: [TaskAmount(key: "a", name: "a", amount: 0, lastUsed: 1)]), .empty)
    }

    func test1위는혼자이거나5만큼앞설때만강조한다() {
        func state(_ p: Int...) -> TaskShareState { .ready(p.map { TaskShareRow(name: "가", percent: $0) }) }
        XCTAssertTrue(state(100).emphasizesFirst)
        XCTAssertTrue(state(26, 21, 9, 44).emphasizesFirst)
        XCTAssertFalse(state(52, 48).emphasizesFirst)
        XCTAssertFalse(TaskShareState.empty.emphasizesFirst)
    }

    func test화면읽기는비중다음에모든AI의한도를읽는다() {
        let rows = [
            ItemRow(item: UsageItem(.claude), weekly: LimitReading(window: .weekly, usedPercent: 86, resetsAt: nil)),
            ItemRow(item: UsageItem(.grok), issue: .needsLogin),
        ]
        let text = TaskShareText.spoken(
            item: UsageItem(.claude), state: .ready([TaskShareRow(name: "블로그 글 초안", percent: 100)]),
            model: BoxModel(rows: rows)
        )
        XCTAssertEqual(text, "클로드 사용량 중 작업별 비중. 최근 24시간 · 이 맥의 기록으로 추정. 블로그 글 초안 100%. "
            + "클로드 주간 한도 86% 사용, 초기화 시각 미확인. 그록 주간 한도 값 없음. 로그인 필요 · 기록 없음")
        XCTAssertEqual(Provider.displayOrder.map { TaskShareText.title(for: UsageItem($0)) }, [
            "제미나이 사용량 중 폴더별 비중", "클로드 사용량 중 작업별 비중", "코덱스 사용량 중 폴더별 비중",
            "그록 사용량 중 작업별 비중", "안티그래비티 사용량 중 폴더별 비중",
        ])
    }

    func test요청수로센비중은어림값이라고말한다() {
        let state = TaskShareState.ready([TaskShareRow(name: "그림 봇", percent: 100)], unit: .requests)
        XCTAssertEqual(state.rows.map(\.name), ["그림 봇"])
        let text = TaskShareText.spoken(item: UsageItem(.grok), state: state, model: BoxModel(rows: []))
        XCTAssertEqual(text, "그록 사용량 중 봇·작업별 비중. 최근 24시간 · 요청 수로 센 어림값. 그림 봇 100%")
    }
}

final class TokenWeightTests: XCTestCase {
    func test종류마다공개가격의비율을쓴다() {
        let t = TokenCounts(input: 100, cacheWrite: 100, longCacheWrite: 40, cacheRead: 1000, output: 10)
        XCTAssertEqual(TokenWeights.codex.amount(t), 405, accuracy: 1e-9, "100 + 75 + 80 + 100 + 50")
        XCTAssertEqual(TokenWeights.claude(model: "claude-opus-5-6", prompt: 0).amount(t), 1420, accuracy: 1e-9,
                       "4 × (100 + 75 + 80 + 50 + 50)")
    }

    func test모델이름앞부분으로고른다() {
        XCTAssertEqual(TokenWeights.claude(model: "claude-haiku-4-5-20251001", prompt: 200_000), .init(scale: 1, cacheRead: 0.1))
        XCTAssertEqual(TokenWeights.claude(model: "claude-haiku-5-5", prompt: 100_000), .init(scale: 0.1, cacheRead: 0.1))
        XCTAssertEqual(TokenWeights.claude(model: "처음 보는 모델", prompt: 0), .init(scale: 5, cacheRead: 0.1))
    }
}

final class JSONLineTests: XCTestCase {

    private func members(_ text: String) -> [String: String]? {
        var out: [String: String] = [:]
        let ok = Array(text.utf8).withUnsafeBufferPointer { buffer in
            let line = JSONLine(buffer)
            return line.eachMember { key, value in
                out[String(decoding: buffer[key], as: UTF8.self)] =
                    line.string(value) ?? String(decoding: buffer[value], as: UTF8.self)
            }
        }
        return ok ? out : nil
    }

    func test칸을나눈다() {
        XCTAssertEqual(
            members(#" { "a" : "x\"}y\\" , "b":{"c":[1,{"d":"]}"}]},"n":12, "t":true ,"k":"\ud55c 글"} "#),
            ["a": #"x"}y\"#, "b": #"{"c":[1,{"d":"]}"}]}"#, "n": "12", "t": "true", "k": "한 글"]
        )
        XCTAssertEqual(members("{}"), [:])
    }

    func test잘렸거나깨진줄은거절한다() {
        let whole = #"{"a":"x\"y","b":{"c":[1,2]},"n":12}"#
        for n in 0..<whole.count { XCTAssertNil(members(String(whole.prefix(n))), "\(n)") }
        for text in ["[1]", "1", "{a:1}", #"{"a" 1}"#, #"{"a":}"#, #"{"a":1 "b":2}"#, whole + "}", "\u{0}\u{0}"] {
            XCTAssertNil(members(text), text)
        }
    }

    func test아주깊게겹쳐도멈추지않는다() {
        let deep = String(repeating: "[", count: 200_000) + String(repeating: "]", count: 200_000)
        XCTAssertNotNil(members(#"{"a":\#(deep)}"#))
    }

    func test말이안되게큰수는버린다() {
        func number(_ text: String) -> Double {
            Array(text.utf8).withUnsafeBufferPointer { JSONLine($0).number(0 ..< $0.count) }
        }
        XCTAssertEqual(number("1234567"), 1_234_567)
        XCTAssertEqual(number("null"), 0)
        for digits in [20, 400, 100_000] { XCTAssertEqual(number(String(repeating: "9", count: digits)), 0, "\(digits)") }
    }

    func test시각을읽는다() {
        XCTAssertEqual(LogTime.seconds("1970-01-02T00:00:01Z"), 86_401)
        let iso = ISO8601DateFormatter()
        for text in ["2026-03-14T10:20:30Z", "2024-02-29T23:59:59Z", "2026-12-31T00:00:00+09:00", "2027-01-01T01:02:03-05:30"] {
            XCTAssertEqual(LogTime.seconds(text), iso.date(from: text)?.timeIntervalSince1970, text)
        }
        XCTAssertEqual(LogTime.seconds("2026-03-14T10:20:30.250Z")!, LogTime.seconds("2026-03-14T10:20:30Z")! + 0.25, accuracy: 1e-6)
        for text in ["", "어제", "2026-03-14", "2026-13-14T10:20:30Z", "2026-03-14T10:20:30", "2026-03-14T10:20:30+0"] {
            XCTAssertNil(LogTime.seconds(text), text)
        }
    }
}

/// 지어낸 기록을 임시 폴더에 두고 훑는다. 진짜 기록은 읽지 않는다.
final class TaskShareScannerTests: XCTestCase {

    private var home: URL!
    private let now = Date()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("usagebox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    // MARK: - 도구

    private func url(_ path: String) -> URL { home.appendingPathComponent(path) }

    private func stamp(_ hoursAgo: Double) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: now.addingTimeInterval(-hoursAgo * 3600))
    }

    private func json(_ value: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self) + "\n"
    }

    /// 만든 시각을 `created`시간 전으로 둔다.
    private func write(_ path: String, _ text: String, created: Double = 1) throws {
        let u = url(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
        try FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-created * 3600)], ofItemAtPath: u.path)
    }

    private func append(_ path: String, _ text: String) throws {
        let h = try FileHandle(forWritingTo: url(path))
        try h.seekToEnd()
        try h.write(contentsOf: Data(text.utf8))
        try h.close()
    }

    private func reply(
        _ session: String, id: String?, output: Int, hoursAgo: Double = 1, cwd: String = "/tmp/여름 여행",
        model: String = "claude-opus-5-6"
    ) -> String {
        var message: [String: Any] = [
            "model": model, "content": [["type": "text", "text": "본문 \"usage\":{\"output_tokens\":999999}"]],
            "usage": ["input_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0,
                      "output_tokens": output],
        ]
        message["id"] = id
        return json(["type": "assistant", "sessionId": session, "timestamp": stamp(hoursAgo), "cwd": cwd, "message": message])
    }

    private func title(_ session: String, custom: String) -> String {
        json(["type": "custom-title", "sessionId": session, "customTitle": custom])
    }

    private func title(_ session: String, ai: String) -> String {
        json(["type": "ai-title", "sessionId": session, "aiTitle": ai])
    }

    private func codex(_ cwd: String, _ counts: [(total: Int, last: Int?, hoursAgo: Double)]) -> String {
        json(["type": "session_meta", "timestamp": stamp(30), "payload": ["cwd": cwd]]) + counts.map { c in
            var info: [String: Any] = ["total_token_usage": ["input_tokens": 0, "cached_input_tokens": 0, "output_tokens": c.total]]
            if let last = c.last { info["last_token_usage"] = ["input_tokens": 0, "cached_input_tokens": 0, "output_tokens": last] }
            return json(["type": "event_msg", "timestamp": stamp(c.hoursAgo), "payload": ["type": "token_count", "info": info]])
        }.joined()
    }

    private func scan(_ scanner: TaskShareScanner, _ provider: Provider = .claude, now: Date? = nil) -> TaskShareState {
        scanner.scan([provider], now: now ?? self.now, isCancelled: { false })![provider]!
    }

    private func scan(_ provider: Provider = .claude) -> TaskShareState { scan(TaskShareScanner(home: home.path), provider) }

    private func ready(_ rows: (String, Int)...) -> TaskShareState {
        .ready(rows.map { TaskShareRow(name: $0.0, percent: $0.1) })
    }

    // MARK: - 클로드

    func test같은응답은줄과파일을통틀어한번만센다() throws {
        // 응답 하나가 세 줄에 나뉘고, 이어 연 대화가 그 응답을 새 파일에 옮겨 적었다.
        let first = reply("a", id: "m1", output: 10) + reply("a", id: "m1", output: 60) + reply("a", id: "m1", output: 60)
        try write(".claude/projects/p/z.jsonl", first + title("a", custom: "앞 작업"), created: 5)
        try write(".claude/projects/p/b.jsonl",
                  reply("b", id: "m1", output: 60) + reply("b", id: "m2", output: 40) + title("b", custom: "이어 연 작업"))
        XCTAssertEqual(scan(), ready(("앞 작업", 60), ("이어 연 작업", 40)))
    }

    func test하위작업은부모에합친다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 50) + title("a", ai: "큰 작업"))
        try write(".claude/projects/p/a/subagents/agent-1.jsonl", reply("다른아이디", id: "m2", output: 30))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m3", output: 20) + title("b", ai: "작은 작업"))
        XCTAssertEqual(scan(), ready(("큰 작업", 80), ("작은 작업", 20)))
    }

    func test하위작업만최근이어도부모의제목을쓴다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 50, hoursAgo: 40) + title("a", custom: "오래 도는 작업"))
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-30 * 3600)], ofItemAtPath: url(".claude/projects/p/a.jsonl").path)
        try write(".claude/projects/p/a/subagents/agent-1.jsonl", reply("a", id: "m2", output: 30))
        XCTAssertEqual(scan(), ready(("오래 도는 작업", 100)))
    }

    func test직접지은제목이먼저이고마지막것을쓴다() throws {
        try write(".claude/projects/p/a.jsonl",
                  reply("a", id: "m1", output: 1) + title("a", custom: "처음") + title("a", custom: "나중\n 제목")
                  + title("a", ai: "자동 제목"))
        XCTAssertEqual(scan(), ready(("나중 제목", 100)))
        try append(".claude/projects/p/a.jsonl", title("a", custom: ""))
        XCTAssertEqual(scan(), ready(("자동 제목", 100)), "지운 제목은 쓰지 않는다")
    }

    func test제목이없으면폴더이름을붙인다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 1))
        XCTAssertEqual(scan(), ready(("폴더 · 여름 여행", 100)))
    }

    func test최근24시간만센다() throws {
        try write(".claude/projects/p/a.jsonl",
                  reply("a", id: "m1", output: 900, hoursAgo: 25) + reply("a", id: "m2", output: 25, hoursAgo: 23) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m3", output: 75) + title("b", ai: "나"))
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner), ready(("나", 75), ("가", 25)))
        // 파일이 그대로여도 시간이 지나면 창에서 빠진다.
        XCTAssertEqual(scan(scanner, now: now.addingTimeInterval(2 * 3600)), ready(("나", 100)))
    }

    func test모델마다가격의차이를반영한다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 100) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m2", output: 1000, model: "claude-haiku-5-5") + title("b", ai: "나"))
        XCTAssertEqual(scan(), ready(("가", 80), ("나", 20)))
    }

    /// 토큰 수가 말이 안 되게 큰 줄이 있어도 앱이 멈추지 않고 나머지로 비중을 낸다.
    func test토큰수가터무니없이길어도멈추지않는다() throws {
        let broken = reply("a", id: "m1", output: 5).replacingOccurrences(
            of: "\"output_tokens\":5", with: "\"output_tokens\":" + String(repeating: "9", count: 400))
        XCTAssertGreaterThan(broken.utf8.count, 500)
        try write(".claude/projects/p/a.jsonl", broken + reply("a", id: "m2", output: 60) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m3", output: 40) + title("b", ai: "나"))
        XCTAssertEqual(scan(), ready(("가", 60), ("나", 40)))
    }

    /// 하이쿠 5.5는 프롬프트(입력, 캐시 쓰기, 캐시 읽기의 합)가 10만을 넘는 요청이 5배다.
    func test하이쿠의긴프롬프트는다섯배다() throws {
        func use(_ session: String, _ id: String, input: Int, write: Int, read: Int, out: Int) -> String {
            json(["type": "assistant", "sessionId": session, "timestamp": stamp(1), "message": [
                "id": id, "model": "claude-haiku-5-5", "usage": [
                    "input_tokens": input, "cache_creation_input_tokens": write,
                    "cache_read_input_tokens": read, "output_tokens": out,
                ],
            ]])
        }
        // 가: 40,000 + 1.25 × 20,000 + 0.1 × 40,000 + 5 × 6,200 = 100,000. 프롬프트가 꼭 100,000이라 그대로다.
        try write(".claude/projects/p/a.jsonl", use("a", "m1", input: 40_000, write: 20_000, read: 40_000, out: 6_200) + title("a", ai: "가"))
        // 나: 읽기 10개만큼 넘었고 출력을 줄여 양은 거의 같다. 5배가 된다.
        try write(".claude/projects/p/b.jsonl", use("b", "m2", input: 40_000, write: 20_000, read: 40_010, out: 6_200) + title("b", ai: "나"))
        XCTAssertEqual(scan(), ready(("나", 83), ("가", 17)))
    }

    /// 이름이 같은 다른 폴더가 함께 보일 때만 윗폴더를 붙인다.
    func test이름이같은폴더는윗폴더로구분한다() throws {
        try write(".codex/sessions/a.jsonl", codex("/tmp/앱/가계부", [(50, 50, 1)]))
        try write(".codex/sessions/b.jsonl", codex("/tmp/웹/가계부", [(30, 30, 1)]))
        try write(".codex/sessions/c.jsonl", codex("/tmp/앱/여행 지도", [(20, 20, 1)]))
        XCTAssertEqual(scan(.codex), ready(("가계부 · 앱", 50), ("가계부 · 웹", 30), ("여행 지도", 20)))

        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 60, cwd: "/tmp/앱/가계부"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m2", output: 40, cwd: "/tmp/웹/가계부"))
        XCTAssertEqual(scan(), ready(("폴더 · 가계부 · 앱", 60), ("폴더 · 가계부 · 웹", 40)))
    }

    // MARK: - 코덱스

    /// 캐시에 쓴 누적값만 줄어도 다시 시작한 것으로 본다.
    func test캐시쓰기누적값이줄어도다시시작한것이다() throws {
        func count(_ write: Int, _ output: Int, last: Int) -> String {
            json(["type": "event_msg", "timestamp": stamp(1), "payload": ["type": "token_count", "info": [
                "total_token_usage": ["input_tokens": write, "cached_input_tokens": 0,
                                      "cache_write_input_tokens": write, "output_tokens": output],
                "last_token_usage": ["input_tokens": 0, "cached_input_tokens": 0, "output_tokens": last],
            ]]])
        }
        try write(".codex/sessions/a.jsonl", codex("/tmp/가", []) + count(100, 10, last: 10) + count(0, 30, last: 30))
        try write(".codex/sessions/b.jsonl", codex("/tmp/나", [(10, 10, 1)]))
        XCTAssertEqual(scan(.codex), ready(("가", 80), ("나", 20)))
    }

    func test누적값은늘어난만큼만센다() throws {
        try write(".codex/sessions/2026/03/14/a.jsonl",
                  codex("/tmp/여행 지도", [(1000, 1000, 30), (1000, 0, 2), (1030, 30, 2), (1030, 30, 1)]))
        try write(".codex/sessions/2026/03/14/b.jsonl", codex("/tmp/가계부", [(20, 20, 3)]))
        try write(".codex/sessions/2026/03/14/c.jsonl", codex("/tmp/여행 지도/", [(50, 50, 3)]))
        XCTAssertEqual(scan(.codex), ready(("여행 지도", 80), ("가계부", 20)))
    }

    func test이어받은누적값과다시시작한누적값() throws {
        try write(".codex/sessions/a.jsonl", codex("/tmp/가", [(5000, 40, 3), (5010, 10, 2), (30, 30, 1)]))
        try write(".codex/sessions/b.jsonl", codex("/tmp/나", [(20, nil, 3)]))
        XCTAssertEqual(scan(.codex), ready(("가", 80), ("나", 20)))
    }

    // MARK: - 제미나이와 안티그래비티

    private let cli = ".gemini/antigravity-cli", app = ".gemini/antigravity"

    private func agyLine(
        _ step: Int, output: Int, input: Int = 0, cached: Int = 0, hoursAgo: Double = 1, model: String? = "gemini-4-neon-high"
    ) -> String {
        var line: [String: Any] = [
            "step_index": step, "type": "PLANNER_RESPONSE", "created_at": stamp(hoursAgo), "content": "본문 \"output_tokens\":99",
            "input_tokens": input, "output_tokens": output, "cache_read_tokens": cached,
        ]
        line["model"] = model
        return json(line)
    }

    private func agy(_ root: String, _ id: String, _ text: String) throws {
        try write("\(root)/brain/\(id)/.system_generated/logs/transcript_full.jsonl", text)
    }

    /// 진짜 목록처럼 WAL 방식의 SQLite 파일을 만든다.
    private func agyList(_ root: String, _ rows: [(id: String, uris: String)], table: String = "conversation_summaries") throws {
        try FileManager.default.createDirectory(at: url(root), withIntermediateDirectories: true)
        var db: OpaquePointer?
        let path = url(root + "/conversation_summaries.db").path
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        var sql = "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS \(table) (conversation_id text PRIMARY KEY, preview text, workspace_uris text);"
        for row in rows { sql += "INSERT OR REPLACE INTO \(table) VALUES ('\(row.id)', '미리보기', '\(row.uris)');" }
        sql += "PRAGMA wal_checkpoint(TRUNCATE);"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        for tail in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + tail) }
    }

    func test제미나이는폴더별로합치고도구와앱을함께센다() throws {
        try agy(cli, "a", agyLine(1, output: 30))
        try agy(cli, "b", agyLine(1, output: 20) + agyLine(2, output: 900, hoursAgo: 25))
        try agy(cli, "c", agyLine(1, output: 40))
        try agy(app, "d", agyLine(1, output: 10))
        try agyList(cli, [
            ("a", #"["file:///tmp/%EC%97%AC%ED%96%89%20%EC%A7%80%EB%8F%84","file:///tmp/가"]"#),
            ("b", #"["file:///tmp/가계부"]"#), ("c", #"["file:///tmp/여행%20지도"]"#),
        ])
        try agyList(app, [("d", #"["file:///tmp/가계부"]"#)])
        XCTAssertEqual(scan(.gemini), ready(("여행 지도", 70), ("가계부", 30)))
    }

    /// 입력 1, 캐시 읽기 0.05, 출력 5. 모델마다 입력 가격이 다르다.
    func test제미나이의종류와모델마다무게가다르다() throws {
        try agy(cli, "a", agyLine(1, output: 10, input: 40, cached: 200))                                        // 3 × 100
        try agy(cli, "b", agyLine(1, output: 0, input: 200, model: "gemini-4-hydrogen-tiered-high"))              // 1.5 × 200
        try agy(cli, "c", agyLine(1, output: 0, input: 100, model: "gemini-4-carbon-medium"))                     // 4 × 100
        try agyList(cli, ["a", "b", "c"].map { ($0, #"["file:///tmp/\#($0)"]"#) })
        XCTAssertEqual(scan(.gemini), ready(("c", 40), ("a", 30), ("b", 30)))
    }

    /// 한 대화에서 모델을 바꿔 쓰면 한도가 갈리는 대로 나눈다. 모델이 없는 줄은 바로 앞을 따른다.
    func test안티그래비티의다른모델은따로센다() throws {
        try agy(cli, "a", agyLine(1, output: 60) + agyLine(2, output: 10, model: "claude-opus-5-5-medium")
                + agyLine(3, output: 10, model: nil) + agyLine(4, output: 20))
        try agy(cli, "b", agyLine(1, output: 20, model: nil))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)])
        let both = TaskShareScanner(home: home.path).scan([.gemini, .antigravity], now: now, isCancelled: { false })
        XCTAssertEqual(both, [.gemini: ready(("가", 80), ("나", 20)), .antigravity: ready(("가", 100))])
        XCTAssertEqual(scan(.antigravity), ready(("가", 100)))
    }

    /// 목록을 읽어도 옆에 새 파일이 생기지 않고, 목록이 그대로다.
    func test대화목록에흔적을남기지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#)])
        let folder = url(cli).path, list = url(cli + "/conversation_summaries.db")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder).sorted()
        XCTAssertEqual(names, ["brain", "conversation_summaries.db"])
        let before = try Data(contentsOf: list), stamp = FileStamp(path: LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db")!)
        XCTAssertNotNil(stamp)
        XCTAssertEqual(scan(.gemini), ready(("가", 100)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), names)
        XCTAssertEqual(try Data(contentsOf: list), before)
        XCTAssertEqual(FileStamp(path: LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db")!), stamp)
    }

    /// 도구가 쓰기 잠금을 쥔 채여도 기다리거나 실패하지 않는다.
    func test도구가쓰는중이어도읽는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#)])
        var db: OpaquePointer?
        sqlite3_open(url(cli + "/conversation_summaries.db").path, &db)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE; INSERT INTO conversation_summaries VALUES ('z','','[]')", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(scan(.gemini), ready(("가", 100)))
        XCTAssertEqual(sqlite3_exec(db, "COMMIT", nil, nil, nil), SQLITE_OK)
    }

    func test대화목록이없거나바뀌었으면자료없음이다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        func both() -> [Provider: TaskShareState]? {
            TaskShareScanner(home: home.path).scan([.gemini, .antigravity, .claude], now: now, isCancelled: { false })
        }
        // 다른 모델이 쓴 것은 없으니 안티그래비티는 기록 없음이고, 클로드는 그대로 나온다.
        let broken: [Provider: TaskShareState] = [.gemini: .unavailable, .antigravity: .empty, .claude: ready(("가", 100))]
        XCTAssertEqual(both(), broken, "목록이 없다")
        try agyList(cli, [("a", "[]")], table: "other")
        XCTAssertEqual(both(), broken, "표가 다르다")
        let list = url(cli + "/conversation_summaries.db")
        try Data("깨진 파일".utf8).write(to: list)
        XCTAssertEqual(both(), broken, "SQLite가 아니다")
        try FileManager.default.removeItem(at: list)
        try agyList("밖", [("a", #"["file:///tmp/가"]"#)])
        try FileManager.default.createSymbolicLink(at: list, withDestinationURL: url("밖/conversation_summaries.db"))
        XCTAssertEqual(both(), broken, "링크는 따라가지 않는다")
    }

    func test폴더없이연대화는한데모은다() throws {
        for (id, output) in [("a", 60), ("b", 30), ("c", 10)] { try agy(cli, id, agyLine(1, output: output)) }
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", ""), ("c", "[]")])
        XCTAssertEqual(scan(.gemini), ready(("가", 60), ("폴더 이름 없음", 40)))
    }

    /// 목록에 아직 없는 대화는 이름 없이 세고, 올라오면 이름을 붙인다.
    func test목록에늦게올라온대화() throws {
        try agy(cli, "a", agyLine(1, output: 80))
        try agy(cli, "b", agyLine(1, output: 20))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#)])
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 80), ("폴더 이름 없음", 20)))
        try agyList(cli, [("b", #"["file:///tmp/나"]"#)])
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 80), ("나", 20)))
        XCTAssertEqual(scanner.lastBytesRead, 0)
        // 모두 찾았으면 목록을 다시 열지 않는다.
        try FileManager.default.removeItem(at: url(cli + "/conversation_summaries.db"))
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 80), ("나", 20)))
    }

    private var list: URL { url(cli + "/conversation_summaries.db") }

    private func open(_ sql: String = "") -> OpaquePointer? {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(list.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return db
    }

    /// 폴더 안 모든 파일의 이름과 내용.
    private func contents(_ folder: String) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: url(folder).path).filter { $0 != "brain" }
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: url(folder + "/" + $0))) })
    }

    /// 도구가 방금 적어 아직 옆의 `-wal`에만 있는 대화도 찾고, 세 파일 모두 그대로 둔다.
    func test아직옮겨적지않은대화도찾는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("z", "[]")])
        let db = open(#"PRAGMA wal_autocheckpoint=0; INSERT INTO conversation_summaries VALUES ('a', '', '["file:///tmp/가"]')"#)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            BEGIN; UPDATE conversation_summaries SET workspace_uris = '["file:///tmp/나"]';
            """, nil, nil, nil), SQLITE_OK)
        let before = try contents(cli)
        XCTAssertEqual(before.count, 3)
        XCTAssertEqual(scan(.gemini), ready(("가", 100)))
        XCTAssertEqual(try contents(cli), before)
    }

    /// 읽는 사이 본 파일이 바뀌거나 `-wal`이 처음부터 다시 쓰였으면 버리고, `-wal` 뒤에 덧붙기만 했으면 쓴다.
    func test읽는사이바뀌었는지본다() throws {
        try agyList(cli, [("a", "가")])
        let db = open("PRAGMA wal_autocheckpoint=0; UPDATE conversation_summaries SET preview = '하나'")
        defer { sqlite3_close(db) }
        func read(_ sql: String) throws -> [String: String]? {
            try SQLiteCopy(path: XCTUnwrap(LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db"))) {
                XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
            }.values("SELECT conversation_id, workspace_uris FROM conversation_summaries WHERE conversation_id = ?", keys: ["a", "b"])
        }
        XCTAssertEqual(try read(""), ["a": "가"])
        XCTAssertEqual(try read("UPDATE conversation_summaries SET workspace_uris = '나'"), ["a": "나"])
        // 본 파일로 옮겨 적었다.
        XCTAssertThrowsError(try read("PRAGMA wal_checkpoint(FULL)")) { XCTAssertEqual($0 as? SQLiteCopy.Failure, .changing) }
        // 다 옮겨 적은 뒤의 첫 쓰기는 -wal을 처음부터 다시 쓴다.
        XCTAssertThrowsError(try read("UPDATE conversation_summaries SET workspace_uris = '다'")) {
            XCTAssertEqual($0 as? SQLiteCopy.Failure, .changing)
        }
        XCTAssertEqual(try read(""), ["a": "다"])
    }

    /// 다른 연결이 쉬지 않고 쓰고 옮겨 적는 동안 읽는다. 맞는 답이거나 «이번에는 모름»이어야 하고 틀린 답은 없다.
    func test쉬지않고쓰는중에읽어도틀리지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 60))
        try agy(cli, "b", agyLine(1, output: 40))
        let rows = [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)]
        try agyList(cli, rows)
        let path = list.path, stop = StopBox(), done = expectation(description: "쓰기 끝")
        Thread.detachNewThread {
            var db: OpaquePointer?
            sqlite3_open(path, &db)
            sqlite3_exec(db, "PRAGMA wal_autocheckpoint=100; PRAGMA synchronous=OFF", nil, nil, nil)
            var n = 0
            while !stop.isSet {
                n += 1
                // 앞쪽을 지우고 다시 넣어 트리의 모양을 계속 바꾼다. 두 대화는 늘 있다.
                var sql = "BEGIN; DELETE FROM conversation_summaries;"
                for (id, uris) in rows { sql += "INSERT INTO conversation_summaries VALUES ('\(id)', '', '\(uris)');" }
                for i in 0..<(n % 40) { sql += "INSERT INTO conversation_summaries VALUES ('0\(n)-\(i)', hex(randomblob(900)), '[]');" }
                stop.failed = stop.failed || sqlite3_exec(db, sql + "COMMIT;", nil, nil, nil) != SQLITE_OK
                usleep(1000)
            }
            sqlite3_close(db)
            done.fulfill()
        }
        var found = 0
        let end = Date().addingTimeInterval(20)
        while found < 15, Date() < end {
            let states = TaskShareScanner(home: home.path).scan([.gemini], now: now, isCancelled: { false })
            guard let state = states?[.gemini] else { continue }
            XCTAssertEqual(state, ready(("가", 60), ("나", 40)))
            found += 1
        }
        stop.set()
        wait(for: [done], timeout: 10)
        XCTAssertFalse(stop.failed, "읽기가 쓰기를 막지 않는다")
        XCTAssertGreaterThan(found, 0)
    }

    private final class StopBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var failed = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }

    /// 어디가 망가졌든 죽거나 멈추지 않고, 원본을 건드리지 않는다.
    func test망가진목록에도죽지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, (0..<300).map { ("n\($0)", #"["file:///tmp/가"]"#) } + [("a", #"["file:///tmp/가"]"#)])
        let whole = try Data(contentsOf: list)
        var seed: UInt64 = 7
        func random(_ below: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % below
        }
        for round in 0..<300 {
            var data = whole
            if round % 5 == 0 { data = data.prefix(random(data.count)) }
            for _ in 0..<(1 + random(40)) where !data.isEmpty {
                // 절반은 머리글과 페이지 앞머리를 노린다.
                let at = random(2) == 0 ? random(data.count) : min(data.count - 1, random(data.count) / 4096 * 4096 + random(110))
                data[at] = UInt8(random(256))
            }
            try data.write(to: list)
            let start = Date()
            _ = TaskShareScanner(home: home.path).scan([.gemini], now: now, isCancelled: { false })
            XCTAssertLessThan(Date().timeIntervalSince(start), 5)
            XCTAssertEqual(try contents(cli), ["conversation_summaries.db": data])
        }
    }

    /// 찾았던 대화가 빠졌다 돌아오면, 목록이 그대로여도 폴더를 다시 찾는다.
    func test돌아온대화의폴더를다시찾는다() throws {
        let claude = "claude-opus-5-5-medium"
        try agy(cli, "a", agyLine(1, output: 1))
        try agy(cli, "b", agyLine(1, output: 1, model: claude))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)])
        // AI를 껐다 켠다.
        let toggled = TaskShareScanner(home: home.path)
        func both() -> [Provider: TaskShareState]? {
            toggled.scan([.gemini, .antigravity], now: now, isCancelled: { false })
        }
        let want: [Provider: TaskShareState] = [.gemini: ready(("가", 100)), .antigravity: ready(("나", 100))]
        XCTAssertEqual(both(), want)
        XCTAssertEqual(scan(toggled, .gemini), ready(("가", 100)))
        XCTAssertEqual(both(), want)
        // 24시간 밖으로 나갔다가 새 줄이 붙는다.
        let aged = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(aged, .gemini), ready(("가", 100)))
        let later = now.addingTimeInterval(30 * 3600)
        XCTAssertEqual(scan(aged, .gemini, now: later), .empty)
        try agy(cli, "a", agyLine(1, output: 1) + agyLine(2, output: 1, hoursAgo: -29))
        try FileManager.default.setAttributes(
            [.modificationDate: later], ofItemAtPath: url(cli + "/brain/a/.system_generated/logs/transcript_full.jsonl").path)
        XCTAssertEqual(scan(aged, .gemini, now: later), ready(("가", 100)))
    }

    /// 커진 만큼이 모두 `-wal`에만 있어도 새 페이지의 대화를 찾는다. 머리글의 쪽 수가 낡았어도 된다.
    func testWAL에서커진목록을읽는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("z", "[]")])
        let small = try Data(contentsOf: list).count
        let db = open("""
        PRAGMA wal_autocheckpoint=0; BEGIN;
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000)
        INSERT INTO conversation_summaries SELECT 'n' || i, hex(randomblob(100)), '[]' FROM n;
        INSERT INTO conversation_summaries VALUES ('a', '', '["file:///tmp/가"]'); COMMIT;
        """)
        defer { sqlite3_close(db) }
        XCTAssertEqual(try Data(contentsOf: list).count, small)
        XCTAssertEqual(scan(.gemini), ready(("가", 100)))
        let copy = try SQLiteCopy(path: XCTUnwrap(LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db")))
        var pages: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA page_count", -1, &pages, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(pages), SQLITE_ROW)
        XCTAssertEqual(copy.headerPages, Int(sqlite3_column_int(pages, 0)))
        sqlite3_finalize(pages)
    }

    /// `-wal`의 쪽 크기가 본 파일과 다르면 짝이 아니다.
    func test쪽크기가다른WAL은쓰지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#)])
        let main = try Data(contentsOf: list)
        try FileManager.default.removeItem(at: list)
        let db = open("PRAGMA page_size=1024; PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE t(x)")
        let wal = try Data(contentsOf: url(cli + "/conversation_summaries.db-wal"))
        sqlite3_close(db)
        XCTAssertGreaterThan(wal.count, 1024)
        try main.write(to: list)
        try wal.write(to: url(cli + "/conversation_summaries.db-wal"))
        XCTAssertThrowsError(try SQLiteCopy(path: XCTUnwrap(LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db")))) {
            XCTAssertEqual($0 as? SQLiteCopy.Failure, .unusable)
        }
        // 읽는 사이 바뀐 것이면 짝이 안 맞는 까닭이 그것일 수 있으니 다시 읽는다.
        XCTAssertThrowsError(try SQLiteCopy(path: XCTUnwrap(LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db"))) {
            try? main.write(to: list)
        }) {
            XCTAssertEqual($0 as? SQLiteCopy.Failure, .changing)
        }
        XCTAssertEqual(scan(.gemini), .unavailable)
    }

    /// WAL 방식에서는 쪽 수가 확정 표시에 있고, 본 파일의 머리글은 낡아 있을 수 있다.
    func test머리글의쪽수가낡아도확정된쪽수로읽는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", "[]")])
        let db = open(#"PRAGMA wal_autocheckpoint=0; UPDATE conversation_summaries SET workspace_uris = '["file:///tmp/가"]'"#)
        var main = try Data(contentsOf: list)
        let wal = try Data(contentsOf: url(cli + "/conversation_summaries.db-wal"))
        sqlite3_close(db)
        let pages = main.count / 4096
        XCTAssertGreaterThan(pages, 1)
        for version in [main[92..<96], Data([9, 9, 9, 9])] {
            main.replaceSubrange(28..<32, with: [0, 0, 0, 1])
            main.replaceSubrange(92..<96, with: version)
            try main.write(to: list)
            try wal.write(to: url(cli + "/conversation_summaries.db-wal"))
            XCTAssertEqual(scan(.gemini), ready(("가", 100)))
            let copy = try SQLiteCopy(path: XCTUnwrap(LogFolder.path(home: home.path, sub: cli + "/conversation_summaries.db")))
            XCTAssertEqual(copy.headerPages, pages)
        }
    }

    /// `-wal`이 망가졌거나 잘렸으면 온전한 거래까지만 쓴다. 이 대화의 폴더는 세 거래에서 차례로 바뀐다.
    func test망가진WAL은온전한데까지만쓴다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/영"]"#)])
        let db = open("PRAGMA wal_autocheckpoint=0")
        for name in ["일", "이", "삼"] {
            let sql = "UPDATE conversation_summaries SET workspace_uris = '[\"file:///tmp/\(name)\"]'"
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        let main = try Data(contentsOf: list), wal = try Data(contentsOf: url(cli + "/conversation_summaries.db-wal"))
        sqlite3_close(db)
        let frame = 24 + 4096
        XCTAssertEqual(wal.count, 32 + 3 * frame)
        func folder(_ wal: Data) throws -> String? {
            try FileManager.default.removeItem(at: url(cli))
            try agy(cli, "a", agyLine(1, output: 1))
            try main.write(to: list)
            try wal.write(to: url(cli + "/conversation_summaries.db-wal"))
            defer { XCTAssertEqual(try? contents(cli).count, 2, "옆 파일을 만들지 않는다") }
            return scan(.gemini).rows.first?.name
        }
        XCTAssertEqual(try folder(wal), "삼")
        XCTAssertEqual(try folder(wal.dropLast(1)), "이", "쓰다 만 마지막 거래")
        XCTAssertEqual(try folder(Data()), "영")
        for (at, name) in [(5, "영"), (26, "영"), (32 + 30, "영"), (32 + frame + 9, "일"), (32 + 2 * frame + 500, "이")] {
            var broken = wal
            broken[at] ^= 1
            XCTAssertEqual(try folder(broken), name, "\(at)")
        }
    }

    /// 여러 페이지에 걸친 거래의 확정 표시가 아직 없으면 그 페이지는 하나도 쓰지 않는다.
    func test확정되지않은거래는쓰지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        let old = #"["file:///tmp/가"]"#
        try agyList(cli, [("a", old)] + (0..<4000).map { ("n\($0)", old) })
        let db = open("PRAGMA wal_autocheckpoint=0; UPDATE conversation_summaries SET preview = '앞' WHERE conversation_id = 'n1'")
        let sql = #"UPDATE conversation_summaries SET workspace_uris = '["file:///tmp/나"]'"#
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let main = try Data(contentsOf: list), wal = try Data(contentsOf: url(cli + "/conversation_summaries.db-wal"))
        sqlite3_close(db)
        for (data, name) in [(wal, "나"), (wal.dropLast(24 + 4096), "가")] {
            try main.write(to: list)
            try data.write(to: url(cli + "/conversation_summaries.db-wal"))
            XCTAssertEqual(scan(.gemini), ready((name, 100)))
        }
    }

    /// 끝나지 않는 조회는 끊는다.
    func test끝나지않는조회는끊는다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [], table: "other")
        sqlite3_close(open("""
        CREATE VIEW conversation_summaries AS WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n)
        SELECT CAST(i AS TEXT) || 'x' AS conversation_id, '[]' AS workspace_uris FROM n
        """))
        let start = Date()
        XCTAssertEqual(scan(.gemini), .unavailable)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    /// 바뀌는 중이라 읽지 못했으면 그 AI를 빼고 준다. 알던 폴더는 그대로이고 다음에 다시 읽는다.
    func test바뀌는중이면다음에다시읽는다() throws {
        try agy(cli, "a", agyLine(1, output: 60))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)])
        sqlite3_close(open("PRAGMA journal_mode=DELETE"))
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 100)))
        // 쓰다 만 거래의 되돌리기 자료가 옆에 있다.
        let journal = url(cli + "/conversation_summaries.db-journal")
        try Data(repeating: 1, count: 600).write(to: journal)
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 100)), "모르는 대화가 없으면 목록을 보지 않는다")
        try agy(cli, "b", agyLine(1, output: 40))
        XCTAssertEqual(scanner.scan([.gemini, .antigravity], now: now, isCancelled: { false }), [.antigravity: .empty])
        try FileManager.default.removeItem(at: journal)
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 60), ("나", 40)))
    }

    /// 폴더를 다 아는 AI는 다른 AI의 모르는 대화나 꺼 둔 AI의 대화에 끌려가지 않는다.
    func test모르는폴더는그것을쓴AI에만영향을준다() throws {
        let claude = "claude-opus-5-5-medium"
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#)])
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 100)))
        try Data("깨진 파일".utf8).write(to: list)
        try agy(cli, "b", agyLine(1, output: 1, model: claude))
        XCTAssertEqual(scan(scanner, .gemini), ready(("가", 100)), "꺼 둔 AI의 대화")
        XCTAssertEqual(scanner.scan([.gemini, .antigravity], now: now, isCancelled: { false }),
                       [.gemini: ready(("가", 100)), .antigravity: .unavailable])
    }

    func test폴더칸이비어있어도나머지는나온다() throws {
        for (id, output) in [("a", 60), ("b", 40)] { try agy(cli, id, agyLine(1, output: output)) }
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", "")])
        sqlite3_close(open("UPDATE conversation_summaries SET workspace_uris = NULL WHERE conversation_id = 'b'"))
        XCTAssertEqual(scan(.gemini), ready(("가", 60), ("폴더 이름 없음", 40)))
    }

    func test모델이름의대소문자를가리지않는다() throws {
        try agy(cli, "a", agyLine(1, output: 10, model: "Gemini-4-Hydrogen") + agyLine(2, output: 10, model: "Claude-Opus-5-5"))
        try agy(cli, "b", agyLine(1, output: 10, model: "gemini-4-hydrogen") + agyLine(2, output: 10, model: "claude-opus-5-5"))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)])
        XCTAssertEqual(scan(.gemini).rows.map(\.percent), [50, 50])
        XCTAssertEqual(scan(.antigravity).rows.map(\.percent), [50, 50])
    }

    /// 꺼 둔 AI만 쓴 대화의 폴더는 찾지 않고, 끄면 알던 것도 잊는다.
    func test켜둔AI의폴더만안다() throws {
        try agy(cli, "a", agyLine(1, output: 1))
        try agy(cli, "b", agyLine(1, output: 1, model: "claude-opus-5-5-medium"))
        try agyList(cli, [("a", #"["file:///tmp/가"]"#), ("b", #"["file:///tmp/나"]"#)])
        let scanner = TaskShareScanner(home: home.path)
        _ = scan(scanner, .gemini)
        XCTAssertEqual(scanner.knownConversations, ["a"])
        _ = scanner.scan([.gemini, .antigravity], now: now, isCancelled: { false })
        XCTAssertEqual(scanner.knownConversations, ["a", "b"])
        _ = scan(scanner, .antigravity)
        XCTAssertEqual(scanner.knownConversations, ["b"])
    }

    // MARK: - 그록

    private func grokUsage(_ turns: [(id: String, hoursAgo: Double, input: Int, cached: Int, output: Int)]) -> String {
        json(["sessionId": "s", "session": ["totalTokens": 999_999], "turns": turns.map {
            ["turnId": $0.id, "endedAt": stamp($0.hoursAgo).replacingOccurrences(of: "Z", with: "+00:00"),
             "inputTokens": $0.input, "cachedReadTokens": $0.cached, "outputTokens": $0.output,
             "reasoningTokens": $0.output / 2, "totalTokens": $0.input + $0.output, "primaryModelId": "grok-4.7"]
        }])
    }

    private func grok(_ id: String, _ usage: String, title: String?, folder: String? = nil, created: Double = 1) throws {
        try write(".grok/agent-host/sessions/\(id)/usage.json", usage, created: created)
        var meta: [String: Any] = ["sessionId": id]
        meta["title"] = title
        meta["workspacePaths"] = folder.map { [$0] }
        try write(".grok/agent-host/sessions/\(id)/meta.json", json(meta))
    }

    /// 입력에서 캐시를 빼고 0.25로, 출력은 3으로 센다. 끝난 때가 24시간 안인 차례만 센다.
    func test그록은제목별로센다() throws {
        // 100 + 0.25 × 400 + 3 × 100 = 500
        try grok("a", grokUsage([("1", 30, 90_000, 0, 90_000), ("2", 2, 500, 400, 100)]), title: "그림 고치기")
        try grok("b", grokUsage([("3", 2, 200, 0, 100)]), title: "")
        XCTAssertEqual(scan(.grok), ready(("그림 고치기", 50), ("제목 없는 작업", 50)))
        try grok("b", grokUsage([("3", 2, 200, 0, 100)]), title: nil, folder: "/tmp/가계부")
        XCTAssertEqual(scan(.grok).rows.map(\.name).sorted(), ["그림 고치기", "폴더 · 가계부"])
    }

    func test그록의같은차례는한번만센다() throws {
        try grok("z", grokUsage([("1", 2, 80, 0, 0)]), title: "앞", created: 5)
        try grok("a", grokUsage([("1", 2, 80, 0, 0), ("2", 1, 20, 0, 0)]), title: "이어 연 것")
        XCTAssertEqual(scan(.grok), ready(("앞", 80), ("이어 연 것", 20)))
    }

    /// 다시 써진 파일은 통째로 다시 읽고, 그대로면 읽지 않는다. 쓰다 만 것이면 앞의 값을 둔다.
    func test그록의파일은바뀔때만다시읽는다() throws {
        try grok("a", grokUsage([("1", 2, 80, 0, 0)]), title: "가")
        try grok("b", grokUsage([("2", 2, 20, 0, 0)]), title: "나")
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .grok), ready(("가", 80), ("나", 20)))
        XCTAssertEqual(scan(scanner, .grok), ready(("가", 80), ("나", 20)))
        XCTAssertEqual(scanner.lastBytesRead, 0)
        let next = grokUsage([("2", 2, 20, 0, 0), ("3", 1, 60, 0, 0)])
        try write(".grok/agent-host/sessions/b/usage.json", String(next.prefix(60)))
        XCTAssertEqual(scan(scanner, .grok), ready(("가", 80), ("나", 20)))
        try write(".grok/agent-host/sessions/b/usage.json", next)
        XCTAssertEqual(scan(scanner, .grok).rows.map(\.percent), [50, 50])
        XCTAssertEqual(scan(scanner, .grok, now: now.addingTimeInterval(22.5 * 3600)), ready(("나", 100)), "파일이 그대로여도 시간이 지나면 빠진다")
    }

    func test그록의모양이바뀌었거나기록이없을때() throws {
        XCTAssertEqual(scan(.grok), .empty)
        try grok("a", grokUsage([("1", 43, 80, 0, 0)]), title: "가")
        XCTAssertEqual(scan(.grok), .empty)
        try grok("a", json(["turns": [["다른 칸": 1]]]), title: "가")
        XCTAssertEqual(scan(.grok), .unavailable)
        try grok("b", grokUsage([("1", 1, 80, 0, 0)]), title: "나")
        XCTAssertEqual(scan(.grok), .unavailable, "일부만으로 낸 비중은 보이지 않는다")
        try FileManager.default.removeItem(at: url(".grok/agent-host/sessions/a"))
        XCTAssertEqual(scan(.grok), ready(("나", 100)))
        let huge = grokUsage([("1", 1, 80, 0, 0)]).replacingOccurrences(of: ":80", with: ":1e300")
        try grok("c", huge, title: "큰 수")
        XCTAssertEqual(scan(.grok), ready(("나", 100)))
        let outside = url("밖의 기록")
        try FileManager.default.moveItem(at: url(".grok/agent-host/sessions/b"), to: outside)
        try FileManager.default.createSymbolicLink(at: url(".grok/agent-host/sessions/b"), withDestinationURL: outside)
        XCTAssertNotEqual(scan(.grok), ready(("나", 100)), "링크는 따라가지 않는다")
    }

    /// 끝난 때가 아직 없는 차례만 빼고, 나머지는 센다.
    func test그록의끝나지않은차례만뺀다() throws {
        let whole = grokUsage([("1", 2, 80, 0, 0), ("2", 1, 20, 0, 0)])
        for open in [#"{"turnId":"3"}"#, #"{"turnId":"3","endedAt":null,"inputTokens":5}"#] {
            try grok("a", whole.replacingOccurrences(of: #""turns":["#, with: #""turns":[\#(open),"#), title: "가")
            XCTAssertEqual(scan(.grok), ready(("가", 100)))
        }
    }

    func test그록의제목을못읽었으면다시읽는다() throws {
        try grok("a", grokUsage([("1", 1, 80, 0, 0)]), title: "가")
        let meta = url(".grok/agent-host/sessions/a/meta.json"), good = try Data(contentsOf: meta)
        let when = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: meta.path)[.modificationDate] as? Date)
        try FileHandle(forWritingTo: meta).write(contentsOf: Data("!".utf8))
        try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: meta.path)
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .grok), ready(("제목 없는 작업", 100)))
        try FileHandle(forWritingTo: meta).write(contentsOf: good.prefix(1))
        try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: meta.path)
        XCTAssertEqual(scan(scanner, .grok), ready(("가", 100)))
    }

    func test그록의파일이링크면읽지않는다() throws {
        try grok("a", grokUsage([("1", 1, 80, 0, 0)]), title: "가")
        XCTAssertEqual(scan(.grok), ready(("가", 100)))
        let file = url(".grok/agent-host/sessions/a/usage.json"), outside = url("밖.json")
        try FileManager.default.moveItem(at: file, to: outside)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
        XCTAssertEqual(scan(.grok), .empty)
    }

    private func grokCLI(
        _ id: String, _ turns: [(hoursAgo: Double, input: Int, cached: Int, output: Int)],
        title: String?, summary: String? = nil, kind: String = "headless", created: Double = 1
    ) throws {
        let sub = ".grok/sessions/%2Ftmp%2F%EA%B0%80%EA%B3%84%EB%B6%80/\(id)/"
        try write(sub + "usage.json", json(["sessionId": id, "session": ["turnCount": turns.count], "turns": turns.enumerated().map {
            ["turnNumber": $0.offset + 1, "endedAt": stamp($0.element.hoursAgo).replacingOccurrences(of: "Z", with: "+00:00"),
             "inputTokens": $0.element.input, "cachedReadTokens": $0.element.cached, "outputTokens": $0.element.output,
             "cacheCreationTokens": 0, "reasoningTokens": 0, "modelCalls": 1, "primaryModelId": "grok-4.7"] as [String: Any]
        }]), created: created)
        var found: [String: Any] = ["info": ["id": id, "cwd": "/tmp/가계부"], "session_kind": kind]
        found["generated_title"] = title
        found["session_summary"] = summary
        try write(sub + "summary.json", json(found))
    }

    private func grokBots(_ names: [String: String]) throws {
        try blob("roster.last-roster", ["rows": names.sorted { $0.key < $1.key }.map { ["id": $0.key, "name": $0.value, "isGroup": false] }])
    }

    private func grokTalk(_ bot: String, _ entries: [(request: String?, hoursAgo: Double)]) throws {
        try blob("transcript.replicas.\(bot)", ["epochHint": 1, "entries": entries.map { entry in
            var out: [String: Any] = ["kind": "message", "role": "user", "message": ["text": "본문 \"requestId\":\"가짜\""],
                                      "timestampMs": (now.timeIntervalSince1970 - entry.hoursAgo * 3600) * 1000]
            out["requestId"] = entry.request
            return out
        }])
    }

    private func blob(_ key: String, _ value: [String: Any]) throws {
        let name = key.replacingOccurrences(of: ".", with: "")
        try write("\(GrokBotRecord.folder)/\(name).kblob",
                  "\"sand.client.slice.account.someone.\(key)\"\n" + json(["schemaVersion": 1, "value": value]))
    }

    private func counted(_ rows: (String, Int)...) -> TaskShareState {
        .ready(rows.map { TaskShareRow(name: $0.0, percent: $0.1) }, unit: .requests)
    }

    func test그록의새기록폴더도제목별로센다() throws {
        try grokCLI("a", [(30, 90_000, 0, 90_000), (2, 500, 400, 100)], title: "그림 고치기", summary: "첫 물음")
        try grokCLI("b", [(3, 200, 0, 100)], title: nil, summary: "첫 물음")
        XCTAssertEqual(scan(.grok), ready(("그림 고치기", 50), ("첫 물음", 50)))
        try grokCLI("b", [(3, 200, 0, 100)], title: nil)
        XCTAssertEqual(scan(.grok).rows.map(\.name).sorted(), ["그림 고치기", "폴더 · 가계부"])
        try grok("old", grokUsage([("1", 4, 500, 0, 0)]), title: "옛 폴더의 것")
        XCTAssertEqual(scan(.grok).rows.map(\.name).sorted(), ["그림 고치기", "옛 폴더의 것", "폴더 · 가계부"])
    }

    func test그록에서갈라한대화와하위작업은두번세지않는다() throws {
        try grokCLI("a", [(5, 60, 0, 0)], title: "처음 것", created: 5)
        try grokCLI("b", [(5, 60, 0, 0), (1, 40, 0, 0)], title: "갈라 한 것", created: 4)
        try grokCLI("c", [(2, 900, 0, 0)], title: "하위 작업", kind: "subagent", created: 3)
        XCTAssertEqual(scan(.grok), ready(("처음 것", 60), ("갈라 한 것", 40)))
    }

    func test그록봇은요청수로센다() throws {
        try grokBots(["1": "그림 봇", "2": "글쓰기 봇", "3": "쉬는 봇"])
        try grokTalk("1", [("가", 30), ("나", 5), ("나", 4), ("다", 3), ("라", 1), (nil, 1)])
        try grokTalk("2", [("마", 2)])
        try grokTalk("3", [("바", 25)])
        XCTAssertEqual(scan(.grok), counted(("그림 봇", 75), ("글쓰기 봇", 25)))
        try grokTalk("4", [("사", 1), ("아", 1), ("자", 1), ("차", 1)])
        XCTAssertEqual(scan(.grok), counted(("이름 없는 봇", 50), ("그림 봇", 38), ("글쓰기 봇", 12)))
    }

    func test그록봇과명령줄작업을함께쓰면모두요청수로센다() throws {
        try grokCLI("a", [(2, 9_000_000, 0, 0), (1, 5, 0, 0)], title: "명령줄 작업")
        XCTAssertEqual(scan(.grok), ready(("명령줄 작업", 100)))
        try grokBots(["1": "그림 봇"])
        try grokTalk("1", [("가", 3), ("나", 2), ("다", 1), ("라", 1), ("마", 1), ("바", 1)])
        XCTAssertEqual(scan(.grok), counted(("그림 봇", 75), ("명령줄 작업", 25)))
    }

    func test그록봇의기록은바뀔때만다시읽고시간이지나면뺀다() throws {
        try grokBots(["1": "그림 봇", "2": "글쓰기 봇"])
        try grokTalk("1", [("가", 20)])
        try grokTalk("2", [("나", 1)])
        try blob("ui.other", ["rows": "다른 자료"])
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner, .grok), counted(("글쓰기 봇", 50), ("그림 봇", 50)))
        XCTAssertEqual(scan(scanner, .grok), counted(("글쓰기 봇", 50), ("그림 봇", 50)))
        XCTAssertEqual(scanner.lastBytesRead, 0)
        XCTAssertEqual(scan(scanner, .grok, now: now.addingTimeInterval(5 * 3600)), counted(("글쓰기 봇", 100)))
        XCTAssertEqual(scan(scanner, .grok, now: now.addingTimeInterval(24 * 3600)), .empty)
        try write("\(GrokBotRecord.folder)/transcriptreplicas1.kblob", "\"a.transcript.replicas.1\"\n{\"value\":")
        XCTAssertEqual(scan(scanner, .grok), counted(("글쓰기 봇", 50), ("그림 봇", 50)), "쓰다 만 것이면 앞의 값을 둔다")
        XCTAssertEqual(scan(.grok), .unavailable, "일부만으로 낸 비중은 보이지 않는다")
    }

    /// 한 AI의 기록을 읽지 못해도 나머지의 비중은 나온다.
    func test한AI가막혀도나머지는나온다() throws {
        try XCTSkipIf(getuid() == 0, "관리자는 모두 읽을 수 있다")
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        try grok("a", grokUsage([("1", 1, 80, 0, 0)]), title: "나")
        try write(".codex/sessions/a.jsonl", codex("/tmp/다", [(20, 20, 1)]))
        try agy(cli, "a", agyLine(1, output: 1))
        try agyList(cli, [("a", #"["file:///tmp/라"]"#)])
        let all = TaskShareScanner.supported
        func state() -> [Provider: TaskShareState]? { TaskShareScanner(home: home.path).scan(all, now: now, isCancelled: { false }) }
        var want: [Provider: TaskShareState] = [
            .claude: ready(("가", 100)), .grok: ready(("나", 100)), .codex: ready(("다", 100)),
            .gemini: ready(("라", 100)), .antigravity: .empty,
        ]
        XCTAssertEqual(state(), want)
        for (folder, blocked) in [(".claude/projects", [Provider.claude]), (".codex/sessions", [.codex]),
                                  (".grok/agent-host/sessions", [.grok]), (cli + "/brain", [.gemini, .antigravity])] {
            chmod(url(folder).path, 0)
            let old = want
            for provider in blocked { want[provider] = .unavailable }
            XCTAssertEqual(state(), want, folder)
            chmod(url(folder).path, 0o755)
            want = old
        }
    }

    // MARK: - 읽는 방식

    func test다음부터는늘어난부분만읽는다() throws {
        let path = ".claude/projects/p/a.jsonl"
        try write(path, reply("a", id: "m1", output: 50) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m2", output: 50) + title("b", ai: "나"))
        let scanner = TaskShareScanner(home: home.path)
        _ = scan(scanner)
        XCTAssertGreaterThan(scanner.lastBytesRead, 0)
        _ = scan(scanner)
        XCTAssertEqual(scanner.lastBytesRead, 0, "바뀐 것이 없으면 읽지 않는다")

        let more = reply("a", id: "m3", output: 100)
        try append(path, more)
        XCTAssertEqual(scan(scanner), ready(("가", 75), ("나", 25)))
        XCTAssertEqual(scanner.lastBytesRead, more.utf8.count)
    }

    func test쓰는중인마지막줄은다음에읽는다() throws {
        let path = ".claude/projects/p/a.jsonl"
        let line = reply("a", id: "m2", output: 60)
        let cut = line.index(line.startIndex, offsetBy: line.count / 2)
        try write(path, reply("a", id: "m1", output: 20) + title("a", ai: "가") + line[..<cut])
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m3", output: 20) + title("b", ai: "나"))
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner).rows.map(\.percent), [50, 50])
        try append(path, String(line[cut...]))
        XCTAssertEqual(scan(scanner), ready(("가", 80), ("나", 20)))
    }

    func test파일이줄거나고쳐쓰이면처음부터다시읽는다() throws {
        let path = ".claude/projects/p/a.jsonl"
        try write(path, reply("a", id: "m1", output: 50) + title("a", ai: "처음"))
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scan(scanner), ready(("처음", 100)))

        func rewrite(_ text: String) throws {   // 같은 파일을 비우고 다시 쓴다
            let h = try FileHandle(forWritingTo: url(path))
            try h.truncate(atOffset: 0)
            try h.write(contentsOf: Data(text.utf8))
            try h.close()
        }
        try rewrite(title("a", ai: "짧게") + reply("a", id: "m2", output: 1))
        XCTAssertEqual(scan(scanner), ready(("짧게", 100)))
        // 더 길어졌지만 앞부분이 달라졌다.
        try rewrite((0..<9).map { reply("a", id: "n\($0)", output: 5) }.joined() + title("a", ai: "길게"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m9", output: 45) + title("b", ai: "나"), created: 2)
        XCTAssertEqual(scan(scanner).rows.map(\.percent), [50, 50], "앞부분도 다시 세고 옛 값은 버린다")
        XCTAssertTrue(scan(scanner).rows.contains { $0.name == "길게" })
        try FileManager.default.removeItem(at: url(".claude/projects/p/b.jsonl"))
        // 지운 파일은 잊는다.
        try FileManager.default.removeItem(at: url(path))
        XCTAssertEqual(scan(scanner), .empty)
    }

    func test깨진줄과아주긴줄은건너뛴다() throws {
        let path = ".claude/projects/p/a.jsonl"
        let huge = json(["type": "user", "sessionId": "a", "message": ["content": String(repeating: "가", count: 4_000_000)]])
        XCTAssertGreaterThan(huge.utf8.count, LogReader.maxLine)
        try write(path, reply("a", id: "m1", output: 30) + "{\"type\":\"assistant\",\n\n\u{0}\u{0}\n" + huge
                  + reply("a", id: "m2", output: 50) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m3", output: 20) + title("b", ai: "나"))
        XCTAssertEqual(scan(), ready(("가", 80), ("나", 20)))
    }

    /// 읽는 자리의 크기와 줄의 경계가 어떻게 만나도 줄을 잃거나 두 번 주지 않는다.
    func test읽는크기와상관없이줄이같다() throws {
        let lines = ["", "a", "bb", String(repeating: "c", count: 15), String(repeating: "d", count: 16),
                     String(repeating: "e", count: 40), "f", "", "gg"]
        try write("x", lines.joined(separator: "\n") + "\n잘린 줄")
        let path = home.resolvingSymlinksInPath().path
        let real = realpath(path, nil)!
        defer { free(real) }
        for chunk in 1...20 {
            for limit in [16, 64] {
                var position = LogPosition()
                var got: [String] = []
                LogReader(chunk: chunk, maxLine: limit).read(
                    String(cString: real) + "/x", from: &position, isCancelled: { false }, restart: {},
                    line: { got.append(String(decoding: $0, as: UTF8.self)) }
                )
                let kept = lines.filter { $0.utf8.count < max(chunk, limit) }
                XCTAssertEqual(got, kept, "\(chunk) \(limit)")
            }
        }
    }

    func test멈추면이어서읽는다() throws {
        let path = ".claude/projects/p/a.jsonl"
        let filler = json(["type": "user", "text": String(repeating: "x", count: 700_000)])
        try write(path, reply("a", id: "m1", output: 5) + String(repeating: filler, count: 6)
                  + reply("a", id: "m2", output: 5) + title("a", ai: "가"))
        let scanner = TaskShareScanner(home: home.path)
        var asked = 0
        XCTAssertNil(scanner.scan([.claude], now: now, isCancelled: { asked += 1; return asked > 3 }))
        let first = scanner.lastBytesRead
        XCTAssertEqual(scan(scanner), ready(("가", 100)))
        XCTAssertGreaterThan(first, 0)
        XCTAssertGreaterThan(scanner.lastBytesRead, 0)
    }

    /// 이미 멈춘 훑기는 폴더도 뒤지지 않는다. 뒤졌다면 폴더가 없어진 것을 보고 읽은 자리를 잊는다.
    func test이미멈췄으면폴더도보지않는다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        let scanner = TaskShareScanner(home: home.path)
        _ = scan(scanner)
        let fm = FileManager.default
        try fm.moveItem(at: url(".claude"), to: url("잠시"))
        XCTAssertNil(scanner.scan([.claude], now: now, isCancelled: { true }))
        try fm.moveItem(at: url("잠시"), to: url(".claude"))
        XCTAssertEqual(scan(scanner), ready(("가", 100)))
        XCTAssertEqual(scanner.lastBytesRead, 0)
    }

    /// 읽지 않게 된 AI의 자료는 곧바로, 훑기가 멈췄어도 버린다.
    func test뺀AI의자료는버린다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        let scanner = TaskShareScanner(home: home.path)
        _ = scan(scanner)
        XCTAssertNil(scanner.scan([.codex], now: now, isCancelled: { true }))
        _ = scan(scanner)
        XCTAssertGreaterThan(scanner.lastBytesRead, 0, "버렸으니 처음부터 다시 읽는다")
    }

    // MARK: - 읽지 않는 것

    func test폴더가없으면기록없음이다() {
        XCTAssertEqual(scan(), .empty)
        XCTAssertEqual(scan(.codex), .empty)
    }

    func test권한이없으면자료없음이고파일하나면그것만뺀다() throws {
        try XCTSkipIf(getuid() == 0, "관리자는 모두 읽을 수 있다")
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        try write(".claude/projects/p/b.jsonl", reply("b", id: "m2", output: 5) + title("b", ai: "나"))
        chmod(url(".claude/projects/p/b.jsonl").path, 0)
        XCTAssertEqual(scan(), ready(("가", 100)))
        chmod(url(".claude/projects").path, 0)
        XCTAssertEqual(scan(), .unavailable)
        chmod(url(".claude/projects").path, 0o755)
    }

    func test심볼릭링크를따라가지않는다() throws {
        let secret = reply("s", id: "s1", output: 500) + title("s", ai: "밖의 작업")
        try write("outside/p/s.jsonl", secret)
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5) + title("a", ai: "가"))
        let fm = FileManager.default
        try fm.createSymbolicLink(at: url(".claude/projects/p/link.jsonl"), withDestinationURL: url("outside/p/s.jsonl"))
        try fm.createSymbolicLink(at: url(".claude/projects/q"), withDestinationURL: url("outside/p"))
        XCTAssertEqual(scan(), ready(("가", 100)))
        // 기록 폴더 자체나 그 위가 링크여도 마찬가지다.
        try fm.createDirectory(at: url(".codex"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: url(".codex/sessions"), withDestinationURL: url("outside"))
        XCTAssertEqual(scan(.codex), .unavailable)
        try fm.removeItem(at: url(".claude"))
        try fm.createDirectory(at: url("elsewhere"), withIntermediateDirectories: true)
        try fm.moveItem(at: url("outside"), to: url("elsewhere/projects"))
        try fm.createSymbolicLink(at: url(".claude"), withDestinationURL: url("elsewhere"))
        XCTAssertEqual(scan(), .unavailable)
    }

    func test고르지않은AI의기록은읽지않는다() throws {
        try write(".claude/projects/p/a.jsonl", reply("a", id: "m1", output: 5))
        let scanner = TaskShareScanner(home: home.path)
        XCTAssertEqual(scanner.scan([.codex], now: now, isCancelled: { false }), [.codex: .empty])
        XCTAssertEqual(scanner.lastBytesRead, 0)
    }

    func test이름을한줄로다듬는다() {
        XCTAssertEqual(TaskName.clean("  가\n\t나\u{202E}다  "), "가 나 다")
        XCTAssertEqual(TaskName.clean("👩‍💻 작업"), "👩‍💻 작업")
        XCTAssertEqual(TaskName.clean(String(repeating: "가", count: 500)).count, 200)
        XCTAssertNil(TaskName.folder(""))
        XCTAssertEqual(TaskName.folder("/tmp/여행 지도/"), "여행 지도")
    }
}
