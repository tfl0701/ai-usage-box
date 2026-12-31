import Foundation

/// 앱이 조회 방법을 알고 있는 AI.
///
/// `antigravity`는 안티그래비티 안에서 클로드와 GPT가 함께 쓰는 한도다.
/// 제미나이와 **같은 조회 명령**의 결과를 쓰므로, 둘 다 켜도 명령은 한 번만 돈다.
public enum Provider: String, CaseIterable, Codable, Sendable {
    case gemini
    case claude
    case codex
    case grok
    case antigravity

    /// 상세 화면과 화면 읽기에 쓰는 한글 표기.
    public var koreanName: String {
        switch self {
        case .gemini: return "제미나이"
        case .claude: return "클로드"
        case .codex: return "코덱스"
        case .grok: return "그록"
        case .antigravity: return "안티그래비티의 클로드·GPT"
        }
    }

    /// 마크가 없을 때 쓰는 대체 글자.
    public var fallbackLetter: String {
        switch self {
        case .gemini: return "제"
        case .claude: return "클"
        case .codex: return "코"
        case .grok: return "그"
        case .antigravity: return "안"
        }
    }

    /// 마크를 가져올 앱 경로. 앱을 실행하지는 않는다. 설치된 것이 없으면 첫 자리를 준다.
    public var markAppPath: String? { markAppPath(home: NSHomeDirectory()) }

    func markAppPath(
        home: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        guard let name = markAppName else { return nil }
        let places = ["/Applications/\(name)", "\(home)/Applications/\(name)"]
        return places.first(where: exists) ?? places[0]
    }

    /// 마크로 쓸 앱의 파일 이름.
    /// 안티그래비티는 전용 앱 아이콘을 쓰지 않고 «안» 글자 타일로 보인다.
    private var markAppName: String? {
        switch self {
        case .gemini: return "Gemini.app"
        case .claude: return "Claude.app"
        case .codex: return "ChatGPT.app"
        case .grok: return "Grok.app"
        case .antigravity: return nil
        }
    }

    /// 메뉴와 박스에 놓이는 차례.
    public static let displayOrder: [Provider] = [.gemini, .claude, .codex, .grok, .antigravity]

    /// 처음 설치 때 켜 두는 것. 안티그래비티만 꺼 둔다.
    public static let defaultEnabled: [Provider] = [.gemini, .claude, .codex, .grok]
}

/// 비율이 뜻하는 것. 직접 추가한 AI는 둘 중 하나를 고른다.
public enum PercentMeaning: String, Codable, Sendable {
    /// 쓴 양 그대로.
    case used
    /// 남은 양. 100에서 뺀다.
    case remaining

    /// 읽은 값을 «쓴 양»으로 바꾼다.
    public func toUsed(_ value: Double) -> Double {
        self == .used ? value : 100 - value
    }
}

/// 직접 추가한 AI의 조회 방법.
///
/// 셸을 거치지 않고 실행 파일과 인수만 돌린다. 여기 든 명령은 앱 설정에 저장되어
/// 다음 조회에도 쓰인다. 명령이 낸 원문 출력은 저장하지 않는다.
public struct CustomProbe: Codable, Sendable, Equatable {
    /// 실행 파일. `/`나 `~/`로 시작하는 경로이거나 PATH에서 찾을 이름.
    public var executable: String
    /// 인수. 따옴표로 묶은 것은 한 덩이로 들어온다.
    public var arguments: [String]
    /// JSON에서 값을 찾을 자리. 점으로 구분하고 배열은 0부터 센다(`limits.0.left`).
    public var weeklyPercentPath: String
    public var weeklyResetPath: String?
    public var fiveHourPercentPath: String?
    public var fiveHourResetPath: String?
    /// 비율의 뜻.
    public var meaning: PercentMeaning

    public init(
        executable: String,
        arguments: [String],
        weeklyPercentPath: String,
        weeklyResetPath: String? = nil,
        fiveHourPercentPath: String? = nil,
        fiveHourResetPath: String? = nil,
        meaning: PercentMeaning = .used
    ) {
        self.executable = executable
        self.arguments = arguments
        self.weeklyPercentPath = weeklyPercentPath
        self.weeklyResetPath = weeklyResetPath
        self.fiveHourPercentPath = fiveHourPercentPath
        self.fiveHourResetPath = fiveHourResetPath
        self.meaning = meaning
    }
}

/// 박스에서 한 칸을 차지하는 항목. 내장이든 직접 추가든 같은 모양이다.
public struct UsageItem: Codable, Sendable, Equatable, Identifiable {
    /// 설정과 보관 자료의 열쇠. 내장은 `Provider.rawValue`다.
    public var id: String
    /// 화면에 보이는 이름.
    public var name: String
    /// 마크가 없을 때 쓰는 글자(한 글자).
    public var letter: String
    /// 마크로 쓸 앱. 없으면 글자 타일을 그린다.
    public var appPath: String?
    /// 내장이면 어떤 것인지. 직접 추가면 nil.
    public var builtin: Provider?
    /// 직접 추가면 조회 방법. 내장이면 nil.
    public var probe: CustomProbe?

    public init(
        id: String,
        name: String,
        letter: String,
        appPath: String? = nil,
        builtin: Provider? = nil,
        probe: CustomProbe? = nil
    ) {
        self.id = id
        self.name = name
        self.letter = letter
        self.appPath = appPath
        self.builtin = builtin
        self.probe = probe
    }

    /// 내장 항목에서 만든다.
    public init(_ provider: Provider) {
        self.init(
            id: provider.rawValue,
            name: provider.koreanName,
            letter: provider.fallbackLetter,
            appPath: provider.markAppPath,
            builtin: provider
        )
    }

    /// 기본 다섯 항목은 지울 수 없고 끌 수만 있다.
    public var isBuiltin: Bool { builtin != nil }

    /// 상세에서 쓰는 짧은 이름. 안티그래비티만 길어서 줄인다.
    public var shortName: String {
        builtin == .antigravity ? "안티그래비티" : name
    }
}

public enum BuiltinItems {
    /// 내장 다섯. 메뉴 순서 그대로.
    public static var all: [UsageItem] { Provider.displayOrder.map(UsageItem.init) }
    /// 처음 설치 때 켜 둘 식별자.
    public static var defaultEnabledIDs: [String] { Provider.defaultEnabled.map(\.rawValue) }
}

/// 한도 창의 종류.
public enum LimitWindow: String, Codable, Sendable {
    case weekly
    case fiveHour
}

/// 한 한도 창의 값. 모두 «쓴 양»으로 통일한다(남은 양을 그대로 넣지 않는다).
public struct LimitReading: Codable, Sendable, Equatable {
    public var window: LimitWindow
    /// 쓴 양. 0...100. 소수 그대로 둔다(표시할 때 반올림).
    public var usedPercent: Double
    /// 초기화 예정 시각. 명령이 주지 않으면 nil.
    public var resetsAt: Date?

    public init(window: LimitWindow, usedPercent: Double, resetsAt: Date?) {
        self.window = window
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public func isBeforeReset(at now: Date) -> Bool {
        resetsAt.map { now < $0 } ?? true
    }
}

/// 항목별 문제 상태. 우선순위는 로그인 필요 → 조회 실패 → 오래된 값 → 정상.
public enum ProviderIssue: String, Codable, Sendable {
    case needsLogin
    case queryFailed
    case staleValue

    /// 안내 줄 앞머리 문구.
    public var label: String {
        switch self {
        case .needsLogin: return "로그인 필요"
        case .queryFailed: return "조회 실패"
        case .staleValue: return "오래된 값"
        }
    }

    /// 낮을수록 먼저. 상태 우선순위.
    public var rank: Int {
        switch self {
        case .needsLogin: return 0
        case .queryFailed: return 1
        case .staleValue: return 2
        }
    }
}

/// 조회가 왜 실패했는지. 사람에게 보여 주는 글이 아니라 분류만 남긴다(원문·계정 ID는 남기지 않는다).
public enum FailureKind: String, Codable, Sendable {
    case notInstalled
    case timedOut
    case exitFailure
    case badOutput
    case needsLogin

    /// 로그인 풀림만 «로그인 필요»로 쓰고, 애매하면 «조회 실패»로 둔다.
    public var issue: ProviderIssue {
        self == .needsLogin ? .needsLogin : .queryFailed
    }
}

/// View 한 줄이 받는 값. View는 이 구조체만 받는다.
public struct ItemRow: Sendable, Equatable, Identifiable {
    public var item: UsageItem
    /// 주간. 저장값조차 없으면 nil.
    public var weekly: LimitReading?
    /// 5시간. 그 AI에 없으면 nil(0%로 그리지 않는다).
    public var fiveHour: LimitReading?
    /// 문제 상태. 정상이면 nil.
    public var issue: ProviderIssue?
    /// 마지막으로 성공한 시각. 갱신 시도 시각으로 바꾸지 않는다.
    public var lastSuccessAt: Date?
    /// 값이 한 번도 없고 지금 첫 조회 중.
    public var isLoading: Bool
    public var lastKnown: CompactChoice?

    public var id: String { item.id }

    public init(
        item: UsageItem,
        weekly: LimitReading? = nil,
        fiveHour: LimitReading? = nil,
        issue: ProviderIssue? = nil,
        lastSuccessAt: Date? = nil,
        isLoading: Bool = false,
        lastKnown: CompactChoice? = nil
    ) {
        self.item = item
        self.weekly = weekly
        self.fiveHour = fiveHour
        self.issue = issue
        self.lastSuccessAt = lastSuccessAt
        self.isLoading = isLoading
        self.lastKnown = lastKnown
    }

    /// 저장된 값이 하나도 없는 줄.
    public var hasNoValue: Bool { weekly == nil }
}

/// 박스 하나가 받는 값 전부.
public struct BoxModel: Sendable, Equatable {
    public var rows: [ItemRow]
    /// 몇 번째 판인가. 엔진이 상태나 설정을 바꿀 때마다 하나씩 오른다.
    ///
    /// 화면은 이 번호로 **옛 모델이 새 모델을 덮는 일**을 막는다. 메인에서 `await`를
    /// 거치는 사이 순서가 뒤바뀌어도, 번호가 더 낮은 모델은 그리지 않는다.
    /// 줄 내용 비교에는 끼지 않는다(`==`는 rows만 본다).
    public var revision: Int

    public init(rows: [ItemRow], revision: Int = 0) {
        self.rows = rows
        self.revision = revision
    }

    public static func == (lhs: BoxModel, rhs: BoxModel) -> Bool {
        lhs.rows == rhs.rows
    }

    /// 켠 항목이 하나도 없다. 박스에 «AI 켜기»만 보인다.
    public var isEmpty: Bool { rows.isEmpty }

    /// 아직 아무것도 조회하지 않은 상태(첫 실행).
    public static func loading(items: [UsageItem] = BuiltinItems.all.filter {
        BuiltinItems.defaultEnabledIDs.contains($0.id)
    }) -> BoxModel {
        BoxModel(rows: items.map { ItemRow(item: $0, isLoading: true) })
    }
}
