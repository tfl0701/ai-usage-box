import Foundation
import UsageBoxCore

/// 그림 저장(--snapshot --scene)에만 쓰는 표본 값.
/// 실제 앱 화면은 UsageEngine이 모은 값만 쓴다. 여기 값은 앱에 섞이지 않는다.
struct SnapshotScene {
    var model: BoxModel
    /// 마우스를 올린 모습(평소 박스 + 상세)을 함께 그린다.
    var showsDetail: Bool = false
    /// 마크를 일부러 대체 글자로 그린다.
    var fallbackMarks: Bool = false
    /// 한 줄에 놓을 칸 수. 0이면 전부 한 줄에.
    var slotsPerRow: Int = 0
    /// 배경 조절 값. 기본은 흰 문서에 맞춘 80/85.
    var background: BackgroundSettings = .default
    /// 시스템 «투명도 줄이기».
    var reduceTransparency: Bool = false
    /// 뒤에 깔 바탕.
    var backdrop: SnapshotBackdrop = .page
    /// 가리킨 AI의 작업별 비중. nil이면 기능을 끈 모습이다.
    var taskPanel: TaskPanel?
    /// 상세를 박스 위로 뒤집어 그린다.
    var detailAbove: Bool = false
}

/// 그림 저장에서 박스 뒤에 깔 바탕.
enum SnapshotBackdrop: String {
    /// 연한 하늘색 바탕.
    case page
    case white
    case black
    /// `--photo`로 준 사진.
    case photo
}

enum SnapshotScenes {

    /// 표본 시각. 그리는 맥의 시간대로 만들어, 어디서 그려도 그림에 같은 글자가 나온다.
    static func local(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, year: Int = 2026) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
        return cal.date(from: c) ?? Date(timeIntervalSince1970: 0)
    }

    static let lastSuccess = local(3, 14, 19, 20)

    private static func weekly(_ p: Double, _ d: Date) -> LimitReading {
        LimitReading(window: .weekly, usedPercent: p, resetsAt: d)
    }

    private static func fiveHour(_ p: Double, _ d: Date) -> LimitReading {
        LimitReading(window: .fiveHour, usedPercent: p, resetsAt: d)
    }

    /// 네 AI가 모두 정상인 모습. 값과 시각은 모두 지어낸 것이다.
    static func normalRows() -> [ItemRow] {
        [
            ItemRow(item: UsageItem(.gemini),
                    weekly: weekly(24, local(3, 20, 14, 42)),
                    fiveHour: fiveHour(41, local(3, 14, 22, 5)),
                    lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(.claude), weekly: weekly(36, local(3, 19, 16, 0)), lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(.codex), weekly: weekly(52, local(3, 16, 19, 34)), lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(.grok), weekly: weekly(62, local(3, 18, 6, 15)), lastSuccessAt: lastSuccess),
        ]
    }

    /// 직접 추가한 항목까지 든 모습. 한도가 넷이라 평소 박스에는 이만큼 켤 수 없고,
    /// 지금은 상세 그림(detail-extra) 하나만 이 줄을 쓴다.
    static func extraRows() -> [ItemRow] {
        [
            // 5시간이 높아 밑줄 친 값이 된다.
            ItemRow(item: UsageItem(.antigravity),
                    weekly: weekly(18, local(3, 21, 10, 0)),
                    fiveHour: fiveHour(88, local(3, 14, 23, 30)),
                    lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(id: "custom.narae", name: "나래", letter: "나"),
                    weekly: weekly(32, local(3, 17, 11, 0)), lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(id: "custom.sol", name: "솔", letter: "솔"),
                    weekly: weekly(100, local(3, 15, 13, 0)), lastSuccessAt: lastSuccess),
            ItemRow(item: UsageItem(id: "custom.byeol", name: "별", letter: "별"),
                    weekly: weekly(13, local(3, 18, 21, 0)), lastSuccessAt: lastSuccess),
        ]
    }

    static let names = [
        "normal",           // 평소
        "weekly-warn",      // 주간 한도 임박
        "five-hour-warn",   // 5시간 한도만 임박
        "query-failed",     // 조회 실패
        "needs-login",      // 로그인 필요
        "stale",            // 오래된 값
        "hover",            // 마우스를 올렸을 때
        "all-100",          // 네 칸 모두 100%
        "loading",          // 첫 조회 중
        "no-record",        // 기록 없음
        "no-icon",          // 아이콘 없음(대체 글자)
        "count-1",          // 1개만 켬 (76×38)
        "count-2",          // 2개 (144×38)
        "all-off",          // 모두 끔 → «AI 켜기»
        "detail-extra",     // 상세에 추가 항목까지
    ]

    static func scene(_ name: String) -> SnapshotScene? {
        var rows = normalRows()
        switch name {
        case "normal":
            return SnapshotScene(model: BoxModel(rows: rows))

        case "weekly-warn":
            rows[2].weekly = weekly(86, local(3, 16, 19, 34))
            rows[3].weekly = weekly(96, local(3, 18, 6, 15))
            return SnapshotScene(model: BoxModel(rows: rows))

        case "five-hour-warn":
            rows[0].fiveHour = fiveHour(98, local(3, 14, 22, 5))
            return SnapshotScene(model: BoxModel(rows: rows))

        case "query-failed":
            rows[2].issue = .queryFailed
            rows[2].lastKnown = CompactRule.choose(weekly: rows[2].weekly, fiveHour: nil)
            return SnapshotScene(model: BoxModel(rows: rows))

        case "needs-login":
            rows[1].issue = .needsLogin
            return SnapshotScene(model: BoxModel(rows: rows))

        case "stale":
            rows[0].issue = .staleValue
            return SnapshotScene(model: BoxModel(rows: rows))

        case "hover":
            rows[0].fiveHour = fiveHour(98, local(3, 14, 22, 5))
            return SnapshotScene(model: BoxModel(rows: rows), showsDetail: true)

        case "all-100":
            rows[0].weekly = weekly(100, local(3, 20, 14, 42))
            rows[0].fiveHour = fiveHour(100, local(3, 14, 22, 5))
            rows[1].weekly = weekly(100, local(3, 19, 16, 0))
            rows[2].weekly = weekly(99.6, local(3, 16, 19, 34))
            rows[3].weekly = weekly(100, local(3, 18, 6, 15))
            return SnapshotScene(model: BoxModel(rows: rows), showsDetail: true)

        case "loading":
            return SnapshotScene(model: BoxModel.loading(), showsDetail: true)

        case "no-record":
            let empty = Provider.defaultEnabled.map {
                ItemRow(item: UsageItem($0), issue: $0 == .claude ? .needsLogin : .queryFailed)
            }
            return SnapshotScene(model: BoxModel(rows: empty), showsDetail: true)

        case "count-1":
            return SnapshotScene(model: BoxModel(rows: Array(rows.prefix(1))))

        case "count-2":
            return SnapshotScene(model: BoxModel(rows: Array(rows.prefix(2))))

        case "all-off":
            return SnapshotScene(model: BoxModel(rows: []))

        case "detail-extra":
            return SnapshotScene(model: BoxModel(rows: rows + Array(extraRows().prefix(2))), showsDetail: true)

        case "no-icon":
            return SnapshotScene(model: BoxModel(rows: rows), fallbackMarks: true)

        default:
            return nil
        }
    }
}

/// 작업별 비중을 켠 상세의 표본. 제목과 폴더 이름, 수는 모두 지어낸 것이다.
enum TaskShareScenes {
    static let names = [
        "task-share",       // 여러 작업
        "task-one",         // 작업 하나
        "task-even",        // 고른 비중
        "task-focus",       // 한 작업에 집중
        "task-many",        // 다섯 개가 넘어 «기타»로 묶음
        "task-long",        // 긴 제목
        "task-untitled",    // 제목 없는 작업
        "task-folders",     // 코덱스는 폴더별
        "task-bots",
        "task-empty",       // 기록 없음
        "task-none",        // 자료 없음
        "task-loading",     // 계산 중
        "task-above",       // 화면 아래쪽이라 위로 뒤집음
        "task-lead-only",   // 화면이 좁아 1위만
    ]

    static func rows() -> [ItemRow] {
        func reading(_ window: LimitWindow, _ percent: Double, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> LimitReading {
            LimitReading(window: window, usedPercent: percent, resetsAt: SnapshotScenes.local(month, day, hour, minute))
        }
        let last = SnapshotScenes.local(12, 25, 13, 10)
        return [
            ItemRow(item: UsageItem(.gemini), weekly: reading(.weekly, 32, 12, 31, 12, 27), lastSuccessAt: last),
            ItemRow(item: UsageItem(.claude), weekly: reading(.weekly, 86, 12, 29, 12, 0), lastSuccessAt: last),
            ItemRow(item: UsageItem(.codex), weekly: reading(.weekly, 29, 12, 27, 8, 51),
                    fiveHour: reading(.fiveHour, 98, 12, 25, 17, 8), lastSuccessAt: last),
            ItemRow(item: UsageItem(.grok), weekly: reading(.weekly, 45, 12, 31, 1, 32), issue: .needsLogin, lastSuccessAt: last),
            ItemRow(item: own, weekly: reading(.weekly, 18, 12, 30, 9, 0), lastSuccessAt: last),
        ]
    }

    /// 직접 추가한 AI. 작업별 자료가 없다.
    private static let own = UsageItem(id: "own", name: "나래", letter: "나")

    static func scene(_ name: String) -> SnapshotScene? {
        func ready(_ names: [String], _ percents: [Int]) -> TaskShareState {
            .ready(zip(names, percents).map { TaskShareRow(name: $0, percent: $1) })
        }
        /// `slots`는 박스에 켠 칸(앞의 `rows()` 차례).
        func make(_ slots: [Int], _ item: UsageItem, _ state: TaskShareState, transparency: Int, brightness: Int,
                  leadOnly: Bool = false, above: Bool = false) -> SnapshotScene {
            SnapshotScene(
                model: BoxModel(rows: slots.map { rows()[$0] }), showsDetail: true,
                background: BackgroundSettings(transparency: transparency, brightness: brightness),
                backdrop: brightness <= 50 ? .black : .page,
                taskPanel: TaskPanel(item: item, state: state, leadOnly: leadOnly),
                detailAbove: above
            )
        }
        let tasks = ["여행 앱 로그인 고치기", "블로그 글 초안", "사진에 날짜 넣기"]
        let four = ready(tasks + ["기타 4개"], [68, 21, 8, 3])
        let claude = UsageItem(.claude)
        switch name {
        case "task-share": return make([0, 1, 2, 3], claude, four, transparency: 80, brightness: 85)
        case "task-one": return make([1], claude, ready(tasks, [100]), transparency: 80, brightness: 95)
        case "task-even": return make([1, 2], claude, ready(tasks, [34, 33, 33]), transparency: 0, brightness: 20)
        case "task-focus": return make([1, 2], claude, ready(tasks, [99, 1]), transparency: 95, brightness: 95)
        case "task-many":
            return make([0, 1, 2], claude, ready(tasks + ["기타 39개"], [26, 18, 12, 44]), transparency: 80, brightness: 20)
        case "task-long":
            let long = "여행 앱 로그인 오류 고치기 — 이메일로 로그인한 뒤 지도를 열면 여행 일정이 사라지는 문제"
            return make([1, 2], claude, ready([long, tasks[1]], [58, 42]), transparency: 0, brightness: 20)
        case "task-untitled":
            return make([1], claude, ready(["폴더 · 여름 여행", tasks[1]], [78, 22]), transparency: 95, brightness: 95)
        case "task-folders":
            return make([1, 2], UsageItem(.codex), ready(["여행 지도", "가계부", "작은 도서관", "기타 4개"], [68, 21, 8, 3]),
                        transparency: 80, brightness: 20)
        case "task-bots":
            let bots = zip(["그림 봇", "글쓰기 봇", "일정 봇", "기타 5개"], [38, 27, 16, 19])
            return make([0, 1, 2, 3], UsageItem(.grok), .ready(bots.map { TaskShareRow(name: $0, percent: $1) }, unit: .requests),
                        transparency: 80, brightness: 85)
        case "task-empty": return make([0, 1, 2, 3], claude, .empty, transparency: 95, brightness: 95)
        case "task-none": return make([0, 1, 2, 4], own, .unavailable, transparency: 80, brightness: 20)
        case "task-loading": return make([1, 2], claude, .calculating, transparency: 0, brightness: 95)
        case "task-above":
            return make([0, 1, 2], claude, ready(tasks, [34, 33, 33]), transparency: 95, brightness: 20, above: true)
        case "task-lead-only": return make([0, 1, 2, 3], claude, four, transparency: 80, brightness: 85, leadOnly: true)
        default: return nil
        }
    }
}

/// 그림 저장 전용: «다른 AI 추가» 창의 세 상태.
/// 실제 명령은 돌리지 않고 결과 영역의 글만 미리 넣는다. 이름과 값은 지어낸 것이다.
enum AddAIScenes {
    nonisolated static let names = ["add-new", "add-success", "add-failure", "add-full"]

    @MainActor
    static func model(_ name: String) -> AddAIModel? {
        let m = AddAIModel(isNameTaken: { _ in false })
        switch name {
        case "add-new":
            return m

        case "add-success":
            m.draft.name = "나래"
            m.draft.command = "narae usage --json"
            m.draft.weeklyPercentPath = "week.left"
            m.draft.weeklyResetPath = "week.reset"
            m.draft.fiveHourPercentPath = "short.left"
            m.draft.meaning = .remaining
            m.state = .success(
                title: "시험 성공",
                detail: ProbeResultText.success(
                    readings: [
                        LimitReading(window: .weekly, usedPercent: 32, resetsAt: nil),
                        LimitReading(window: .fiveHour, usedPercent: 12, resetsAt: nil),
                    ],
                    meaning: .remaining
                )
            )
            return m

        // 박스에 이미 넷이 켜져 있을 때: 버튼이 «추가»로 바뀌고 안내가 한 줄 붙는다.
        case "add-full":
            m.boxIsFull = true
            m.draft.name = "나래"
            m.draft.command = "narae usage --json"
            m.draft.weeklyPercentPath = "week.left"
            m.draft.weeklyResetPath = "week.reset"
            m.draft.fiveHourPercentPath = "short.left"
            m.draft.meaning = .remaining
            m.state = .success(
                title: "시험 성공",
                detail: ProbeResultText.success(
                    readings: [
                        LimitReading(window: .weekly, usedPercent: 32, resetsAt: nil),
                        LimitReading(window: .fiveHour, usedPercent: 12, resetsAt: nil),
                    ],
                    meaning: .remaining
                )
            )
            return m

        case "add-failure":
            m.draft.name = "나래"
            m.draft.command = "narae usage --json"
            m.draft.weeklyPercentPath = "week.value"
            m.draft.weeklyResetPath = "week.reset"
            m.draft.fiveHourPercentPath = "short.left"
            m.draft.meaning = .remaining
            m.state = .failure(
                title: "주간 비율을 찾지 못했습니다",
                detail: "주간 비율 자리를 week.left로 바꾼 뒤 다시 시험하세요.",
                field: .weeklyPercent
            )
            m.badField = .weeklyPercent
            return m

        default:
            return nil
        }
    }
}

/// 배경 조절 값에 따라 글자가 읽히는지 눈으로 보는 장면.
enum BackgroundSamples {

    /// 네 칸의 모습이 모두 다르게: 32% 일반 · 86% 주의 · 98% 임박(5시간, 밑줄) · 자물쇠.
    static func rows() -> [ItemRow] {
        var rows: [ItemRow] = []
        rows.append(ItemRow(
            item: UsageItem(.gemini),
            weekly: LimitReading(window: .weekly, usedPercent: 32,
                                 resetsAt: SnapshotScenes.local(3, 20, 14, 42)),
            fiveHour: LimitReading(window: .fiveHour, usedPercent: 41,
                                   resetsAt: SnapshotScenes.local(3, 14, 22, 5)),
            lastSuccessAt: SnapshotScenes.lastSuccess
        ))
        rows.append(ItemRow(
            item: UsageItem(.claude),
            weekly: LimitReading(window: .weekly, usedPercent: 86,
                                 resetsAt: SnapshotScenes.local(3, 19, 16, 0)),
            lastSuccessAt: SnapshotScenes.lastSuccess
        ))
        rows.append(ItemRow(
            item: UsageItem(.codex),
            weekly: LimitReading(window: .weekly, usedPercent: 52,
                                 resetsAt: SnapshotScenes.local(3, 16, 19, 34)),
            fiveHour: LimitReading(window: .fiveHour, usedPercent: 98,
                                   resetsAt: SnapshotScenes.local(3, 14, 22, 5)),
            lastSuccessAt: SnapshotScenes.lastSuccess
        ))
        var grok = ItemRow(item: UsageItem(.grok), lastSuccessAt: SnapshotScenes.lastSuccess)
        grok.issue = .needsLogin
        rows.append(grok)
        return rows
    }

    /// 바탕 3 × 밝기 3 × 투명도 3 = 27장. 이름은 `bg-<바탕>-b<밝기>-t<투명도>`.
    static let backdrops: [(String, SnapshotBackdrop)] = [
        ("white", .white), ("black", .black), ("photo", .photo),
    ]
    static let brightnesses = [0, 50, 100]
    static let transparencies = [0, 50, 95]

    static var names: [String] {
        var out: [String] = []
        for (label, _) in backdrops {
            for b in brightnesses {
                for t in transparencies {
                    out.append("bg-\(label)-b\(b)-t\(t)")
                }
            }
        }
        // 기본값(80/85)을 세 바탕에.
        out += backdrops.map { "bg-default-\($0.0)" }
        // 상세: 밝은 글자(밝기 20)와 어두운 글자(밝기 85).
        out += ["bg-detail-dark", "bg-detail-light"]
        // 100%·밑줄·오류 기호를 기본값으로 사진 위에(가장 까다로운 바탕).
        out += ["bg-symbols-photo", "bg-symbols-white"]
        return out
    }

    static func scene(_ name: String) -> SnapshotScene? {
        guard name.hasPrefix("bg-") else { return nil }
        let model = BoxModel(rows: rows())

        if name.hasPrefix("bg-symbols-") {
            // 100%(작은 글자) · 가위표 · 시계 · 조회 중 점.
            var items: [ItemRow] = []
            items.append(ItemRow(
                item: UsageItem(.gemini),
                weekly: LimitReading(window: .weekly, usedPercent: 100,
                                     resetsAt: SnapshotScenes.local(3, 20, 14, 42)),
                lastSuccessAt: SnapshotScenes.lastSuccess
            ))
            var failed = ItemRow(item: UsageItem(.claude), lastSuccessAt: SnapshotScenes.lastSuccess)
            failed.issue = .queryFailed
            items.append(failed)
            var stale = ItemRow(
                item: UsageItem(.codex),
                weekly: LimitReading(window: .weekly, usedPercent: 52,
                                     resetsAt: SnapshotScenes.local(3, 16, 19, 34)),
                lastSuccessAt: SnapshotScenes.local(3, 13, 8, 0)
            )
            stale.issue = .staleValue
            items.append(stale)
            items.append(ItemRow(item: UsageItem(.grok), isLoading: true))   // 첫 조회 중
            return SnapshotScene(
                model: BoxModel(rows: items),
                background: .default,
                backdrop: name.hasSuffix("photo") ? .photo : .white
            )
        }

        if name == "bg-detail-dark" {
            return SnapshotScene(model: model, showsDetail: true,
                                 background: BackgroundSettings(transparency: 80, brightness: 20),
                                 backdrop: .black)
        }
        if name == "bg-detail-light" {
            return SnapshotScene(model: model, showsDetail: true,
                                 background: BackgroundSettings(transparency: 80, brightness: 85),
                                 backdrop: .white)
        }
        if name.hasPrefix("bg-default-") {
            let label = String(name.dropFirst("bg-default-".count))
            guard let backdrop = backdrops.first(where: { $0.0 == label })?.1 else { return nil }
            return SnapshotScene(model: model, background: .default, backdrop: backdrop)
        }

        // bg-<바탕>-b<밝기>-t<투명도>
        let parts = name.dropFirst(3).split(separator: "-")
        guard parts.count == 3,
              let backdrop = backdrops.first(where: { $0.0 == String(parts[0]) })?.1,
              let b = Int(parts[1].dropFirst()), let t = Int(parts[2].dropFirst())
        else { return nil }
        return SnapshotScene(
            model: model,
            background: BackgroundSettings(transparency: t, brightness: b),
            backdrop: backdrop
        )
    }
}

/// 그림 저장 전용: 배경 조절 창의 두 모습.
enum BackgroundScenes {
    nonisolated static let names = ["background-window", "background-reduced"]

    @MainActor
    static func model(_ name: String) -> BackgroundModel? {
        switch name {
        case "background-window":
            return BackgroundModel(settings: .default, reduceTransparency: false)
        case "background-reduced":
            // 저장값은 80% 그대로인 채 실제 투명도만 0으로 잠긴다.
            return BackgroundModel(settings: .default, reduceTransparency: true)
        default:
            return nil
        }
    }
}
