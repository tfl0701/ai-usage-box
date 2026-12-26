import Foundation
import UsageBoxCore

/// 작업별 비중을 켜고 끄고, 켜진 동안만 뒤에서 계산한다.
///
/// 꺼져 있으면 훑는 객체를 만들지도 않으므로 기록 파일을 열지 않는다. 끄면 도는 계산을 멈추고
/// 얻은 이름을 모두 버린다.
@MainActor
final class TaskShareCenter {
    /// AI마다의 비중. 꺼져 있으면 nil. 여기 없는 AI는 작업별 자료가 없는 것이다.
    private(set) var shares: [String: TaskShareState]? {
        didSet { if shares != oldValue { onChange?(shares) } }
    }
    var onChange: (([String: TaskShareState]?) -> Void)?

    private let makeScanner: () -> any TaskShareScanning
    private let queue = DispatchQueue(label: "usagebox.task-share", qos: .background)
    private var scanner: (any TaskShareScanning)?
    private var providers: Set<Provider> = []
    /// 도는 계산의 멈춤 손잡이.
    private var stop: StopFlag?
    /// 도는 중에 또 부탁받았으면 끝난 뒤 한 번 더 돈다.
    private var again = false

    init(makeScanner: @escaping () -> any TaskShareScanning = { TaskShareScanner() }) {
        self.makeScanner = makeScanner
    }

    /// 켜고 끄거나 박스에 보이는 AI가 바뀌었을 때. 보이지 않는 AI의 기록은 읽지 않는다.
    func apply(isOn: Bool, items: [UsageItem]) {
        guard isOn else {
            cancel()
            scanner = nil
            providers = []
            shares = nil
            return
        }
        let wanted = TaskShareScanner.supported.intersection(items.compactMap(\.builtin))
        guard shares == nil || wanted != providers else { return }
        // 돌던 계산은 옛 목록으로 읽는 중이다. 멈추고 지금 목록으로 다시 돈다. 읽은 데까지는 이어서 쓴다.
        cancel()
        providers = wanted
        let old = shares ?? [:]
        shares = Dictionary(uniqueKeysWithValues: wanted.map { ($0.rawValue, old[$0.rawValue] ?? .calculating) })
        // 읽을 AI가 하나도 없으면 읽어 둔 제목도 남기지 않는다.
        if wanted.isEmpty { scanner = nil }
        refresh()
    }

    private func cancel() {
        stop?.set()
        stop = nil
        again = false
    }

    /// 늘어난 기록만 다시 읽는다. 꺼져 있으면 아무 일도 하지 않는다.
    func refresh() {
        guard shares != nil, !providers.isEmpty else { return }
        guard stop == nil else { again = true; return }
        let scanner = self.scanner ?? makeScanner()
        self.scanner = scanner
        let flag = StopFlag()
        stop = flag
        let providers = self.providers
        let work = UncheckedBox(scanner)
        queue.async {
            let found = work.value.scan(providers, now: Date(), isCancelled: { flag.isSet })
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.finish(found, flag: flag) }
            }
        }
    }

    private func finish(_ found: [Provider: TaskShareState]?, flag: StopFlag) {
        // 멈춘 뒤에 늦게 온 결과는 버린다.
        guard stop === flag else { return }
        stop = nil
        if let found, var next = shares {
            for (provider, state) in found where providers.contains(provider) { next[provider.rawValue] = state }
            shares = next
        }
        if again {
            again = false
            refresh()
        }
    }
}

/// 다른 스레드에서 도는 계산에 멈추라고 알린다.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
