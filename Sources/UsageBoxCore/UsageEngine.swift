import Foundation

/// 회사 하나의 보관 상태. 마지막 성공 값과 그 시각을 끌고 간다(재시작 뒤에도).
public struct ProviderState: Codable, Sendable, Equatable {
    public var readings: [LimitReading] = []
    /// 마지막으로 성공한 시각. 실패 때 갱신 시도 시각으로 바꾸지 않는다.
    public var lastSuccessAt: Date?
    /// 마지막 조회가 실패했으면 그 분류. 성공하면 지운다.
    public var lastFailure: FailureKind?

    public init(readings: [LimitReading] = [], lastSuccessAt: Date? = nil, lastFailure: FailureKind? = nil) {
        self.readings = readings
        self.lastSuccessAt = lastSuccessAt
        self.lastFailure = lastFailure
    }
}

/// 디스크에 남기는 전부. 원문 응답과 계정 ID는 담지 않는다.
public struct UsageState: Codable, Sendable, Equatable {
    public var providers: [String: ProviderState] = [:]

    public init() {}

    public subscript(_ id: String) -> ProviderState {
        get { providers[id] ?? ProviderState() }
        set { providers[id] = newValue }
    }

    /// 지운 항목의 보관 값도 함께 버린다.
    public mutating func forget(_ id: String) { providers.removeValue(forKey: id) }

    /// 지금 쓰는 항목만 남긴다.
    public mutating func keepOnly(_ ids: Set<String>) {
        providers = providers.filter { ids.contains($0.key) }
    }
}

public struct StatePolicy: Sendable {
    /// 마지막 성공 후 이만큼 지나면 «오래된 값». 기본 15분(자동 새로고침 세 번을 놓친 만큼).
    public var staleAfter: TimeInterval
    /// 조회 한 번의 시간 제한.
    public var timeout: TimeInterval
    /// 자동 새로고침 간격.
    public var refreshInterval: TimeInterval

    public init(staleAfter: TimeInterval = 15 * 60, timeout: TimeInterval = 45, refreshInterval: TimeInterval = 5 * 60) {
        self.staleAfter = staleAfter
        self.timeout = timeout
        self.refreshInterval = refreshInterval
    }

    public static let `default` = StatePolicy()
}

public enum StateMapper {
    /// 문제가 겹치면 이 차례로 하나만 보인다: 로그인 필요 → 조회 실패 → 오래된 값 → 정상.
    public static func row(item: UsageItem, state: ProviderState, now: Date, policy: StatePolicy) -> ItemRow {
        let weekly = state.readings.first { $0.window == .weekly }
        let fiveHour = state.readings.first { $0.window == .fiveHour }

        var issue: ProviderIssue?
        if let failure = state.lastFailure {
            issue = failure.issue
        } else if let last = state.lastSuccessAt, now.timeIntervalSince(last) >= policy.staleAfter {
            issue = .staleValue
        }

        // 값도 없고 실패 기록도 없다 = 첫 조회를 기다리는 중.
        let isLoading = state.readings.isEmpty && state.lastFailure == nil

        let lastKnown = issue == .queryFailed
            ? CompactRule.choose(
                weekly: weekly.flatMap { $0.isBeforeReset(at: now) ? $0 : nil },
                fiveHour: fiveHour.flatMap { $0.isBeforeReset(at: now) ? $0 : nil }
            )
            : nil

        return ItemRow(
            item: item,
            weekly: weekly,
            fiveHour: fiveHour,
            issue: issue,
            lastSuccessAt: state.lastSuccessAt,
            isLoading: isLoading,
            lastKnown: lastKnown
        )
    }

    public static func model(items: [UsageItem], state: UsageState, now: Date, policy: StatePolicy) -> BoxModel {
        BoxModel(rows: items.map { row(item: $0, state: state[$0.id], now: now, policy: policy) })
    }
}

/// 디스크 보관.
public struct UsageStore: Sendable {
    public var url: URL

    public init(url: URL = AppPaths.stateFile) { self.url = url }

    public func load() -> UsageState {
        guard let data = try? Data(contentsOf: url) else { return UsageState() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(UsageState.self, from: data)) ?? UsageState()
    }

    public func save(_ state: UsageState) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(state) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// 켠 항목을 동시에 조회하고 상태를 끌고 간다. 겹쳐 돌지 않는다.
public actor UsageEngine {
    private var state: UsageState
    private var config: ItemConfig
    private let makeJobs: @Sendable ([UsageItem]) -> [any UsageJob]
    private let store: UsageStore?
    public let policy: StatePolicy
    private var refreshing = false
    /// 조회 중에 또 요청이 오면(예: 잠에서 깬 순간) 끝난 뒤 한 번 더 돌 표시.
    private var refreshAgain = false
    /// 지금 도는 회차에서 일거리마다 쥐고 있는 취소 손잡이.
    /// 그 일거리가 값을 내는 항목이 **모두** 꺼지거나 지워졌을 때만 당긴다.
    /// (agy처럼 켜진 항목과 나눠 쓰는 실행은 끝내지 않는다.)
    private var inFlight: [(ids: [String], cancel: CommandCancel)] = []
    /// 몇 번째 판인가. 상태나 설정이 바뀔 때마다 오른다. 내보내는 모델에 실어 준다.
    private var revision = 0
    /// 메인이 매긴 설정 순번. 이보다 낮은 `apply`는 늦게 온 것이므로 무시한다.
    private var appliedSeq = 0
    /// 새 판이 나올 때마다 부른다. **누가 시작한 조회든** 화면이 갱신되게.
    private var publish: (@Sendable (BoxModel) -> Void)?

    public init(
        config: ItemConfig = .initial,
        policy: StatePolicy = .default,
        store: UsageStore? = UsageStore(),
        makeJobs: @escaping @Sendable ([UsageItem]) -> [any UsageJob] = { JobPlanner.jobs(for: $0) },
        publish: (@Sendable (BoxModel) -> Void)? = nil
    ) {
        self.config = config
        self.policy = policy
        self.store = store
        self.makeJobs = makeJobs
        self.publish = publish
        self.state = store?.load() ?? UsageState()
    }

    /// 새 판을 받을 곳을 정한다(화면). 앱이 켜질 때 한 번만 부른다.
    public func onNewModel(_ sink: @escaping @Sendable (BoxModel) -> Void) {
        publish = sink
    }

    /// 지금 켠 항목.
    public var items: [UsageItem] { config.enabledItems }
    public var currentConfig: ItemConfig { config }

    /// 설정이 바뀌었다. 끈 항목의 결과는 이후 버린다.
    ///
    /// 버리는 단위는 **항목 하나씩**이다. 하나를 껐다고 켜 둔 나머지의 정상 결과까지
    /// 버리지 않는다(아래 `runOnce`가 항목마다 조회 당시의 정의와 맞댄다).
    /// - Parameter seq: 메인에서 바뀐 차례대로 매긴 번호. 이보다 낮은 호출은 무시한다.
    ///   (두 Task가 뒤바뀐 차례로 들어와도 옛 설정이 새 설정을 덮지 않게.)
    @discardableResult
    public func apply(config next: ItemConfig, seq: Int = .max) -> BoxModel {
        guard seq >= appliedSeq else { return currentModel() }
        appliedSeq = seq
        config = next
        // 지운 직접 추가 항목의 보관 값도 버린다.
        let living = Set(next.orderedItems.map(\.id))
        state.keepOnly(living)
        store?.save(state)
        revision += 1

        // 더는 필요 없어진 조회를 끝낸다. 켜진 항목이 하나라도 남은 일거리는 그대로 둔다.
        let 켠것 = Set(next.enabledItems.map(\.id))
        for job in inFlight where job.ids.allSatisfy({ !켠것.contains($0) }) {
            job.cancel.cancel()
        }
        let model = currentModel()
        publish?(model)
        return model
    }

    /// 한 항목의 보관 값을 버린다(직접 추가 항목을 지울 때).
    public func forget(id: String) {
        state.forget(id)
        store?.save(state)
        revision += 1
        publish?(currentModel())
    }

    /// 시험으로 이미 받은 값을 첫 조회로 쓴다(중복 실행하지 않는다).
    public func seed(id: String, readings: [LimitReading], at when: Date = Date()) {
        var s = state[id]
        s.readings = readings
        s.lastSuccessAt = when
        s.lastFailure = nil
        state[id] = s
        store?.save(state)
        revision += 1
        publish?(currentModel())
    }

    public func currentModel(now: Date = Date()) -> BoxModel {
        var model = StateMapper.model(items: config.enabledItems, state: state, now: now, policy: policy)
        model.revision = revision
        return model
    }

    public var isRefreshing: Bool { refreshing }

    /// 켠 항목을 동시에 조회한다. 겹쳐 돌지 않는다.
    ///
    /// 이미 돌고 있으면 «끝난 뒤 한 번 더»만 표시하고 지금 값을 돌려준다.
    /// 잠에서 깬 순간 이미 조회가 돌고 있어도 깬 뒤의 값을 한 번은 더 받게 된다.
    @discardableResult
    public func refresh(now: Date = Date()) async -> BoxModel {
        if refreshing {
            refreshAgain = true
            return currentModel(now: now)
        }
        refreshing = true
        defer { refreshing = false; refreshAgain = false }

        var model = await runOnce(now: now)
        // **더 돌 일이 있는 동안 반복한다.** 한 번만 더 돌면, 연달아 켠 AI가
        // 다음 자동 갱신(기본 5분)까지 «조회 중»에 머문다.
        //
        // 도는 동안 요청이 몇 번 오든 표시 하나로 합쳐져 **다음 한 회차**가 된다.
        // 작업이 취소되면 더 돌지 않고 빠져나온다(끝없이 돌지 않게).
        while refreshAgain && !Task.isCancelled {
            refreshAgain = false
            model = await runOnce(now: Date())
        }
        return model
    }

    private func runOnce(now: Date) async -> BoxModel {
        let timeout = policy.timeout
        let 켠것 = config.enabledItems
        // 조회할 때의 항목 정의. 돌아온 뒤 지금 설정과 맞대 **항목마다** 버릴지 정한다.
        let 조회한정의 = Dictionary(uniqueKeysWithValues: 켠것.map { ($0.id, $0) })
        guard !켠것.isEmpty else { return currentModel(now: now) }

        let jobs = makeJobs(켠것)
        let handles = jobs.map { (ids: $0.itemIDs, cancel: CommandCancel()) }
        inFlight = handles
        defer { inFlight = [] }

        let results = await withTaskGroup(of: [String: CollectResult].self) { group -> [String: CollectResult] in
            for (i, job) in jobs.enumerated() {
                let cancel = handles[i].cancel
                group.addTask { await Self.run(job, now: now, timeout: timeout, cancel: cancel) }
            }
            var acc: [String: CollectResult] = [:]
            for await r in group { acc.merge(r) { a, _ in a } }
            return acc
        }

        let finishedAt = Date()
        // 지금도 켜져 있고, 조회할 때와 정의가 같은 항목만 반영한다.
        // 끄거나 고친 항목의 늦은 결과는 그 항목만 버린다.
        let 살아있는 = Dictionary(uniqueKeysWithValues: config.enabledItems.map { ($0.id, $0) })
        for (id, result) in results where 살아있는[id] != nil && 살아있는[id] == 조회한정의[id] {
            // **앱이 멈춘 회차는 적지 않는다.** 껐다 바로 다시 켠 항목에 우리가 멈춘 것이
            // 실패로 남지 않게, 상태를 그대로 두고 한 회차 더 돌려 다시 조회한다.
            if result.cancelled {
                refreshAgain = true
                continue
            }
            var s = state[id]
            // **주간 값이 있어야 성공이다.** 5시간 값만 온 응답으로 저장값을 덮으면
            // 평소 표시가 근거 없이 바뀌므로, 조회 실패로 치고 이전 값을 그대로 둔다.
            if let readings = result.readings, readings.contains(where: { $0.window == .weekly }) {
                s.readings = readings
                s.lastSuccessAt = finishedAt
                s.lastFailure = nil
            } else {
                // 실패해도 마지막 성공 값과 시각은 그대로 둔다.
                s.lastFailure = result.failure ?? .badOutput
            }
            state[id] = s
        }
        store?.save(state)
        revision += 1
        let model = currentModel(now: finishedAt)
        // 누가 시작한 회차든 끝나면 화면이 갱신되게 한다.
        publish?(model)
        return model
    }

    /// 조회는 막히는 일이라 협조 스레드를 붙잡지 않게 따로 돌린다.
    private static func run(
        _ job: any UsageJob, now: Date, timeout: TimeInterval, cancel: CommandCancel
    ) async -> [String: CollectResult] {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: job.run(now: now, timeout: timeout, cancel: cancel))
            }
        }
    }
}
