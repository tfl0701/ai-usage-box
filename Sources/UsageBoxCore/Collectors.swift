import Foundation

/// 한 번 조회한 결과.
public struct CollectResult: Sendable {
    public var readings: [LimitReading]?
    public var failure: FailureKind?
    /// **앱이 스스로 멈춘 결과.** 그 AI의 잘못이 아니므로 상태에 적지 않는다.
    public var cancelled: Bool

    public init(readings: [LimitReading]?, failure: FailureKind?, cancelled: Bool = false) {
        self.readings = readings
        self.failure = failure
        self.cancelled = cancelled
    }

    public static func ok(_ r: [LimitReading]) -> CollectResult { CollectResult(readings: r, failure: nil) }
    public static func fail(_ k: FailureKind) -> CollectResult { CollectResult(readings: nil, failure: k) }
    /// 앱이 멈춰서 결과가 없다. 기록하지 않고 다시 조회한다.
    public static func stopped() -> CollectResult {
        CollectResult(readings: nil, failure: nil, cancelled: true)
    }
}

/// 파싱이 실패했을 때 stderr에 로그인 문구가 있으면 «로그인 필요»로 바꾼다.
/// 도구마다 로그인 안내를 stdout이 아니라 stderr로 내보내기 때문이다.
func failureKind(for error: Error, stderr: Data) -> FailureKind {
    guard let e = error as? UsageParseError else { return .exitFailure }
    if e == .needsLogin { return .needsLogin }
    if ParseSupport.looksLikeLoginRequired(String(decoding: stderr, as: UTF8.self)) { return .needsLogin }
    return e.failureKind
}

/// 로그인 안내는 도구마다 stderr로도 stdout으로도 나온다. 둘 다 본다.
/// 출력이 길 수 있으니 앞 8KB만 본다(안내는 늘 앞쪽에 있다).
func looksLikeLoginRequired(_ outcome: CommandOutcome) -> Bool {
    func head(_ d: Data) -> String { String(decoding: d.prefix(8 * 1024), as: UTF8.self) }
    return ParseSupport.looksLikeLoginRequired(head(outcome.stderr))
        || ParseSupport.looksLikeLoginRequired(head(outcome.stdout))
}

/// 파싱하기 전에 거를 것을 한곳에서 본다. 정상이면 nil.
///
/// **0이 아닌 종료 코드는 실패다.** 실패한 명령이 낸 숫자를 정상값으로 쓰지 않게,
/// 출력이 있어도 파서에 넘기지 않는다.
func failureBeforeParsing(_ outcome: CommandOutcome) -> FailureKind? {
    if outcome.timedOut { return .timedOut }
    if outcome.overflowed { return .badOutput }
    if outcome.exitCode != 0 { return looksLikeLoginRequired(outcome) ? .needsLogin : .exitFailure }
    if outcome.stdout.isEmpty { return looksLikeLoginRequired(outcome) ? .needsLogin : .exitFailure }
    return nil
}

/// 파싱 전에 거를 것을 한곳에서 본다. 정상이면 nil.
/// 앱이 멈춘 회차는 실패가 아니라 «멈춤»이다.
func preflight(_ outcome: CommandOutcome) -> CollectResult? {
    if outcome.cancelled { return .stopped() }
    if let kind = failureBeforeParsing(outcome) { return .fail(kind) }
    return nil
}

/// 한 항목을 조회하는 일꾼. 어느 항목인지는 일거리(UsageJob)가 들고 있다.
///
/// 두 판 모두 **반드시** 구현한다. 기본 구현을 두지 않으므로, 취소를 받는 판을
/// 빠뜨리면 컴파일이 안 된다(취소가 조용히 무시되는 일을 막는다).
public protocol UsageCollector: Sendable {
    /// 한 번 조회한다. 기록에 원문이나 계정 ID를 남기지 않는다.
    func collect(now: Date, timeout: TimeInterval) -> CollectResult
    /// 중간에 그만두라는 표시를 함께 받는 판.
    func collect(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> CollectResult
}

/// Finder에서 켠 앱에는 셸 PATH가 없다. 절대 경로와 꼭 필요한 환경만 준다.
public enum CollectorEnvironment {
    public static var home: String { NSHomeDirectory() }

    public static func base() -> [String: String] {
        var env: [String: String] = [
            "HOME": home,
            "PATH": (commonFolders() + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":"),
            "LANG": "en_US.UTF-8",
            "TERM": "dumb",
            "NO_COLOR": "1",
        ]
        if let user = ProcessInfo.processInfo.environment["USER"] { env["USER"] = user }
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = tmp }
        return env
    }

    /// 네 도구를 모두 여기서 찾는다. `base()`가 주는 PATH의 앞 세 폴더와 차례가 같다.
    public static func commonFolders(home: String = CollectorEnvironment.home) -> [String] {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    }

    /// 도구 하나를 찾을 차례. 그 도구만 쓰는 자리를 먼저 보고, 다음에 공통 폴더를 본다.
    /// `fallbacks`는 따로 설치한 것이 없을 때만 쓰도록 맨 뒤에 본다.
    public static func candidates(
        _ name: String, ownPaths: [String] = [], fallbacks: [String] = [],
        home: String = CollectorEnvironment.home
    ) -> [String] {
        ownPaths + commonFolders(home: home).map { "\($0)/\(name)" } + fallbacks
    }

    /// 맥 앱에 함께 들어 있는 도구의 경로. 앱을 둘 수 있는 두 응용 프로그램 폴더를 모두 본다.
    public static func bundledTool(
        app: String, path: String, home: String = CollectorEnvironment.home
    ) -> [String] {
        ["/Applications", "\(home)/Applications"].map { "\($0)/\(app)/Contents/\(path)" }
    }

    /// Claude 맥 앱이 내려받아 두고 쓰는 `claude`. 새 버전부터 늘어놓는다.
    ///
    /// 폴더 이름에 버전이 들어 있어 Claude 앱이 올라가면 자리가 바뀐다. 그래서 고정 경로로 적지 않고
    /// 부를 때마다 폴더를 다시 읽는다.
    /// 보기: claude-code/2.1.358/2e91923ba1d1/claude.app/Contents/MacOS/claude
    public static func claudeAppTools(home: String = CollectorEnvironment.home) -> [String] {
        func names(_ dir: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted {
                $0.compare($1, options: .numeric) == .orderedDescending
            }
        }
        let root = "\(home)/Library/Application Support/Claude/claude-code"
        return names(root).filter { $0.first?.isNumber == true }.flatMap { version in
            names("\(root)/\(version)").map { "\(root)/\(version)/\($0)/claude.app/Contents/MacOS/claude" }
        }
    }

    /// 첫 번째로 실행할 수 있는 경로.
    public static func firstExecutable(_ candidates: [String]) -> String? {
        candidates.first(where: isRunnable)
    }

    /// 실행할 수 있는 **파일**인가. 폴더도 «실행 가능»으로 나오므로 따로 거른다.
    static func isRunnable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// 모든 조회 명령을 돌리는 중립 폴더. 이 앱은 여기에 아무 파일도 두지 않는다.
    /// 앱을 켠 자리가 어디든, 그 폴더의 설정이나 자료를 도구가 읽지 않게 한다.
    public static func neutralDirectory() -> String {
        let dir = AppPaths.supportDirectory.appendingPathComponent("probe", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }
}

public enum AppPaths {
    /// 앱 묶음 없이 돌 때(`swift run`, `swift test`) 쓰는 폴더 이름.
    static let unbundledFolder = "io.github.tfl0701.usagebox.unbundled"

    /// 보관 폴더 이름. 번들 ID마다 달라서, 다른 ID로 만든 시험판과 자료가 섞이지 않는다.
    static func folderName(bundleID: String?) -> String {
        // 폴더 하나의 이름으로만 쓰이게 한다. `.`과 `..`은 다른 폴더를 가리키므로,
        // 빈 토막이 있는 ID(앞뒤 점, 이어진 점)는 쓰지 않는다. build.sh도 같은 것을 거절한다.
        guard let id = bundleID?.replacingOccurrences(of: "/", with: "_"),
              id.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty })
        else { return unbundledFolder }
        return id
    }

    /// 앱 묶음(.app)으로 켰을 때만 번들 ID를 준다. `swift test`에서는 시험 도구 자신의
    /// ID가 잡히므로 그것을 앱의 ID로 쓰지 않는다.
    static func appBundleID(_ bundle: Bundle = .main) -> String? {
        bundle.bundleURL.pathExtension == "app" ? bundle.bundleIdentifier : nil
    }

    /// 상태 파일과 중립 폴더를 두는 자리.
    public static let supportDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent(folderName(bundleID: appBundleID()), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static var stateFile: URL { supportDirectory.appendingPathComponent("state.json") }
}

// MARK: - Claude

/// `claude -p "/usage"`. 모델을 부르지 않는 지역 명령이라 비용이 들지 않는다.
/// 대화 기록·훅·MCP·플러그인·CLAUDE.md를 남기거나 돌리지 않게 세 가지를 붙인다.
///  --safe-mode               훅·MCP·플러그인·CLAUDE.md·사용자 명령을 끈다(인증은 그대로)
///  --no-session-persistence  대화를 디스크에 저장하지 않는다
///  --strict-mcp-config       바깥 MCP 설정을 무시한다
/// 여기에 --tools "" 로 도구를 없애고, 빈 중립 폴더에서 stdin 없이 돌린다.
public struct ClaudeCollector: UsageCollector {
    private let givenPaths: [String]?

    /// 따로 설치한 `claude`가 먼저다. 없으면 Claude 맥 앱에 든 것을 조회할 때마다 새로 찾는다.
    public var executablePaths: [String] {
        givenPaths ?? CollectorEnvironment.candidates("claude", fallbacks: CollectorEnvironment.claudeAppTools())
    }

    public init(executablePaths: [String]? = nil) { givenPaths = executablePaths }

    public static let arguments = [
        "--safe-mode",
        "--no-session-persistence",
        "--strict-mcp-config",
        "--tools", "",
        "-p", "/usage",
        "--output-format", "json",
    ]

    public func collect(now: Date, timeout: TimeInterval) -> CollectResult {
        collect(now: now, timeout: timeout, cancel: CommandCancel())
    }

    public func collect(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> CollectResult {
        guard let exe = CollectorEnvironment.firstExecutable(executablePaths) else {
            return .fail(.notInstalled)
        }
        let deadline = Date().addingTimeInterval(timeout)
        let outcome: CommandOutcome
        do {
            outcome = try CommandRunner.run(
                executable: exe,
                arguments: Self.arguments,
                environment: CollectorEnvironment.base(),
                timeout: timeout,
                workingDirectory: CollectorEnvironment.neutralDirectory(),
                cancel: cancel
            )
        } catch {
            return .fail(.exitFailure)
        }
        if let early = preflight(outcome) { return early }
        do {
            return .ok(try ClaudeUsageParser.parse(cliJSON: outcome.stdout, now: now))
        } catch {
            // 파싱이 안 되면 stderr의 로그인 문구도 본다.
            let kind = failureKind(for: error, stderr: outcome.stderr)
            // 로그인이 없어도 `/usage`는 오류 없이 이번 실행의 비용만 답한다. 한도 줄이 없으면 로그인을 물어본다.
            guard kind != .needsLogin, error as? UsageParseError == .missingField("Current week") else {
                return .fail(kind)
            }
            let signedOut = isSignedOut(exe, timeout: max(1, deadline.timeIntervalSinceNow), cancel: cancel)
            if cancel.isCancelled { return .stopped() }
            return .fail(signedOut ? .needsLogin : kind)
        }
    }

    /// `claude auth status`가 로그인이 없다고 **분명히** 답했나. 읽지 못하면 아니라고 본다.
    /// 로그인이 없으면 종료 코드가 1이므로 종료 코드는 따지지 않는다.
    private func isSignedOut(_ exe: String, timeout: TimeInterval, cancel: CommandCancel) -> Bool {
        guard let outcome = try? CommandRunner.run(
            executable: exe,
            arguments: ["auth", "status"],
            environment: CollectorEnvironment.base(),
            timeout: timeout,
            workingDirectory: CollectorEnvironment.neutralDirectory(),
            cancel: cancel
        ), let status = try? ParseSupport.json(outcome.stdout) else { return false }
        return status["loggedIn"] as? Bool == false
    }
}

// MARK: - Codex

/// `codex app-server`에 줄 단위 JSON을 넣는다.
/// initialize(id 1) → initialized → account/rateLimits/read(id 2). 끝나면 띄운 것을 끈다.
public struct CodexCollector: UsageCollector {
    public var executablePaths: [String]

    public init(executablePaths: [String]? = nil) {
        self.executablePaths = executablePaths ?? CollectorEnvironment.candidates(
            "codex",
            // ChatGPT 앱에 함께 들어 있는 codex.
            ownPaths: CollectorEnvironment.bundledTool(
                app: "ChatGPT.app", path: "Resources/codex-cli/bin/codex"
            )
        )
    }

    public func collect(now: Date, timeout: TimeInterval) -> CollectResult {
        collect(now: now, timeout: timeout, cancel: CommandCancel())
    }

    public func collect(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> CollectResult {
        guard let exe = CollectorEnvironment.firstExecutable(executablePaths) else {
            return .fail(.notInstalled)
        }
        return askOverStdio(
            executable: exe, arguments: ["app-server"],
            requests: [
                #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"usage-box","title":"usage-box","version":"1.0.1"}}}"#,
                #"{"jsonrpc":"2.0","method":"initialized","params":{}}"#,
                #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"#,
            ],
            answerID: 2, timeout: timeout, cancel: cancel
        ) {
            try CodexUsageParser.parse(responseLine: $0)
        }
    }
}

/// 줄 단위 JSON으로 묻고 답하는 도구에 `requests`를 넣고, 번호가 `answerID`인 답 한 줄을 읽는다.
/// - Parameter leavesPolitely: 답을 받은 뒤 입력을 닫고 스스로 끝나기를 잠깐 기다린다.
private func askOverStdio(
    executable: String,
    arguments: [String],
    requests: [String],
    answerID: Double,
    timeout: TimeInterval,
    cancel: CommandCancel,
    leavesPolitely: Bool = false,
    greetingID: Double? = nil,
    parse: (Data) throws -> [LimitReading]
) -> CollectResult {
    if cancel.isCancelled { return .stopped() }
    // 끝내기·거두기·닫기는 모두 이 스레드가 한다. 바깥에서는 표시만 켠다.
    var child: ChildProcess?
    var answered = false
    defer {   // 끝나든 실패하든 띄운 것을 끈다.
        if answered, leavesPolitely, let child {
            child.closeStdin()
            _ = child.wait(deadline: Date().addingTimeInterval(2.0))
            child.finishOrTerminate()
            child.closeReaders()
        } else {
            child?.terminateGroup()
        }
    }
    do {
        let c = try ChildProcess(
            executable: executable,
            arguments: arguments,
            environment: CollectorEnvironment.base(),
            pipeStdin: true,
            workingDirectory: CollectorEnvironment.neutralDirectory()
        )
        child = c
        let opening = greetingID == nil ? requests.count : 1
        for line in requests.prefix(opening) { c.write(line: line) }

        let deadline = Date().addingTimeInterval(timeout)
        // 요청하지 않은 알림이 먼저 오므로 그 번호의 응답이 나올 때까지 줄을 읽는다.
        //
        // 기다림을 짧게 쪼갠다. 그래야 «그만» 표시를 본다. 표시만으로는 기다리는
        // 스레드가 깨지 않으므로(바깥에서 파이프를 닫아 주지 않는다) 0.1초마다
        // 스스로 확인하는 쪽을 택했다.
        while Date() < deadline {
            if cancel.isCancelled { return .stopped() }
            let slice = min(deadline, Date().addingTimeInterval(0.1))
            guard let line = c.out.readLine(deadline: slice) else {
                // 줄이 없을 뿐인지, 더 나올 게 없는지 가린다.
                if c.out.isAtEOF || c.out.isFinished { break }
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = ParseSupport.double(obj["id"])
            if let greetingID, id == greetingID, obj["method"] == nil {
                for line in requests.dropFirst(opening) { c.write(line: line) }
                continue
            }
            guard id == answerID else { continue }
            answered = true
            do {
                return .ok(try parse(data))
            } catch {
                return .fail(failureKind(for: error, stderr: c.err.drain()))
            }
        }
        // 응답 전에 파이프가 닫혔으면 기다린 게 아니라 그냥 끝난 것이다.
        // 시간 초과로 치지 말고 종료 실패로 하고, stderr의 로그인 문구를 본다.
        if c.out.isAtEOF {
            let errText = String(decoding: c.err.drain(), as: UTF8.self)
            return .fail(ParseSupport.looksLikeLoginRequired(errText) ? .needsLogin : .exitFailure)
        }
        return .fail(.timedOut)
    } catch let e as UsageParseError {
        return .fail(e.failureKind)
    } catch {
        return .fail(.exitFailure)
    }
}

// MARK: - Grok

/// 먼저 `grok usage --json`에 묻는다. 이 명령은 grok의 배경 서비스가 답하는데, grok.com 계정으로
/// 로그인한 맥에서는 그 서비스가 돌지 않아 «Run /usage inside grok instead»라며 거절하기도 한다.
/// 그때는 grok의 /usage 화면과 같은 값을 `grok agent stdio`에 묻는다. 대화는 만들지 않는다.
public struct GrokCollector: UsageCollector {
    public var executablePaths: [String]

    public init(executablePaths: [String]? = nil) {
        self.executablePaths = executablePaths ?? CollectorEnvironment.candidates(
            "grok", ownPaths: ["\(CollectorEnvironment.home)/.grok/bin/grok"]
        )
    }

    public func collect(now: Date, timeout: TimeInterval) -> CollectResult {
        collect(now: now, timeout: timeout, cancel: CommandCancel())
    }

    public func collect(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> CollectResult {
        let deadline = Date().addingTimeInterval(timeout)
        let first = simpleJSONCollect(
            paths: executablePaths, arguments: ["usage", "--json"],
            timeout: timeout, cancel: cancel
        ) {
            try GrokUsageParser.parse(json: $0)
        }
        // 거절은 그냥 실패한 명령으로 보인다. 문구는 바뀔 수 있어 따지지 않는다.
        guard first.failure == .exitFailure,
              let exe = CollectorEnvironment.firstExecutable(executablePaths) else { return first }
        return askOverStdio(
            executable: exe, arguments: ["agent", "stdio"],
            requests: [
                #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{},"clientInfo":{"name":"usage-box","version":"1.0.1"}}}"#,
                #"{"jsonrpc":"2.0","id":2,"method":"_x.ai/billing","params":{}}"#,
            ],
            answerID: 2, timeout: max(1, deadline.timeIntervalSinceNow), cancel: cancel,
            // grok이 로그인 정보를 새로 적는 중에 끊지 않게 한다.
            leavesPolitely: true,
            greetingID: 1
        ) {
            try GrokUsageParser.parse(billingLine: $0)
        }
    }
}

/// 한 번 돌려 JSON 하나를 받는 흔한 꼴.
private func simpleJSONCollect(
    paths: [String],
    arguments: [String],
    timeout: TimeInterval,
    cancel: CommandCancel? = nil,
    parse: (Data) throws -> [LimitReading]
) -> CollectResult {
    guard let exe = CollectorEnvironment.firstExecutable(paths) else { return .fail(.notInstalled) }
    let outcome: CommandOutcome
    do {
        outcome = try CommandRunner.run(
            executable: exe,
            arguments: arguments,
            environment: CollectorEnvironment.base(),
            timeout: timeout,
            workingDirectory: CollectorEnvironment.neutralDirectory(),
            cancel: cancel
        )
    } catch {
        return .fail(.exitFailure)
    }
    if let early = preflight(outcome) { return early }
    do {
        return .ok(try parse(outcome.stdout))
    } catch {
        // 파싱이 안 되면 stderr의 로그인 문구도 본다.
        return .fail(failureKind(for: error, stderr: outcome.stderr))
    }
}

// MARK: - 일거리

/// 한 번 돌려 **여러 항목**의 결과를 낼 수 있는 조회 일거리.
/// 제미나이와 안티그래비티가 같은 명령을 나눠 쓰기 때문에 수집기보다 한 겹 위가 필요하다.
public protocol UsageJob: Sendable {
    /// 이 일거리가 값을 내는 항목 식별자.
    var itemIDs: [String] { get }
    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult]
    /// 중간에 그만두라는 표시를 함께 받는 판.
    ///
    /// **기본 구현을 두지 않는다.** 그래야 새 일거리가 이 판을 빠뜨렸을 때
    /// 취소가 조용히 무시되지 않고 컴파일에서 걸린다.
    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult]
}

/// 수집기 하나를 항목 하나에 잇는다.
struct SingleJob: UsageJob {
    let id: String
    let collector: any UsageCollector
    var itemIDs: [String] { [id] }
    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
        [id: collector.collect(now: now, timeout: timeout)]
    }

    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
        [id: collector.collect(now: now, timeout: timeout, cancel: cancel)]
    }
}

/// `agy usage --json` 을 **한 번만** 돌려 제미나이와 안티그래비티를 함께 읽는다.
/// 한쪽만 켜면 그쪽만 읽고, 둘 다 끄면 이 일거리를 만들지 않는다.
struct AgyJob: UsageJob {
    /// 항목 식별자 → 읽을 바구니 id.
    let wants: [(id: String, weekly: String, fiveHour: String)]
    var executablePaths: [String] = CollectorEnvironment.candidates(
        "agy",
        // Gemini 앱에 함께 들어 있는 agy. 따로 설치한 agy가 있으면 그것을 그대로 쓴다.
        fallbacks: CollectorEnvironment.bundledTool(app: "Gemini.app", path: "Helpers/agy")
    )

    var itemIDs: [String] { wants.map(\.id) }

    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
        run(now: now, timeout: timeout, cancel: CommandCancel())
    }

    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
        guard let exe = CollectorEnvironment.firstExecutable(executablePaths) else {
            return 모두(.fail(.notInstalled))
        }
        let outcome: CommandOutcome
        do {
            outcome = try CommandRunner.run(
                executable: exe, arguments: ["usage", "--json"],
                environment: CollectorEnvironment.base(), timeout: timeout,
                workingDirectory: CollectorEnvironment.neutralDirectory(),
                cancel: cancel
            )
        } catch {
            return 모두(.fail(.exitFailure))
        }
        if let early = preflight(outcome) { return 모두(early) }
        // 같은 응답을 항목마다 제 바구니로 읽는다.
        var out: [String: CollectResult] = [:]
        for want in wants {
            do {
                out[want.id] = .ok(try AgyUsageParser.parse(
                    json: outcome.stdout, weeklyID: want.weekly, fiveHourID: want.fiveHour
                ))
            } catch {
                out[want.id] = .fail(failureKind(for: error, stderr: outcome.stderr))
            }
        }
        return out
    }

    private func 모두(_ r: CollectResult) -> [String: CollectResult] {
        Dictionary(uniqueKeysWithValues: wants.map { ($0.id, r) })
    }
}

/// 직접 추가한 AI 하나를 조회한다.
struct CustomJob: UsageJob {
    let id: String
    let probe: CustomProbe
    var itemIDs: [String] { [id] }

    func run(now: Date, timeout: TimeInterval) -> [String: CollectResult] {
        run(now: now, timeout: timeout, cancel: CommandCancel())
    }

    func run(now: Date, timeout: TimeInterval, cancel: CommandCancel) -> [String: CollectResult] {
        switch ProbeRunner.run(probe, timeout: timeout, cancel: cancel) {
        case .success(let readings): return [id: .ok(readings)]
        case .stopped: return [id: .stopped()]
        case .failure(_, _, _, let kind): return [id: .fail(kind)]
        }
    }
}

/// 켠 항목으로 돌릴 일거리를 짠다.
public enum JobPlanner {
    public static func jobs(for items: [UsageItem]) -> [any UsageJob] {
        var out: [any UsageJob] = []

        // agy를 쓰는 항목을 한 일거리로 묶는다.
        var agyWants: [(id: String, weekly: String, fiveHour: String)] = []
        for item in items {
            switch item.builtin {
            case .gemini:
                agyWants.append((item.id, AgyUsageParser.geminiWeekly, AgyUsageParser.geminiFiveHour))
            case .antigravity:
                agyWants.append((item.id, AgyUsageParser.antigravityWeekly, AgyUsageParser.antigravityFiveHour))
            case .claude:
                out.append(SingleJob(id: item.id, collector: ClaudeCollector()))
            case .codex:
                out.append(SingleJob(id: item.id, collector: CodexCollector()))
            case .grok:
                out.append(SingleJob(id: item.id, collector: GrokCollector()))
            case .none:
                if let probe = item.probe { out.append(CustomJob(id: item.id, probe: probe)) }
            }
        }
        if !agyWants.isEmpty { out.append(AgyJob(wants: agyWants)) }
        return out
    }
}

// MARK: - 직접 추가한 명령 돌리기

/// 사용자가 넣은 명령을 돌려 사용량을 읽는다.
/// **셸을 거치지 않고** 실행 파일과 인수만 쓴다. 표준 입력은 닫는다.
/// 명령은 다음에도 쓰도록 이 앱의 설정에 저장된다. 명령이 낸 원문 출력은 저장하지 않는다.
public enum ProbeRunner {
    public enum Outcome: Sendable {
        case success([LimitReading])
        /// **앱이 멈췄다.** 그 명령의 잘못이 아니므로 실패로 적지 않는다.
        case stopped
        /// 추가 창 결과 영역에 그대로 보여 줄 글.
        case failure(title: String, message: String, field: ProbeField?, kind: FailureKind)
    }

    /// 추가 창의 시험은 15초를 넘기면 실행을 중단한다. 창 앞에서 오래 기다리지 않게.
    public static let testTimeout: TimeInterval = 15

    public static func run(
        _ probe: CustomProbe,
        timeout: TimeInterval = testTimeout,
        cancel: CommandCancel? = nil
    ) -> Outcome {
        if isRelativePath(probe.executable) {
            return .failure(
                title: "명령을 실행하지 못했습니다",
                message: relativePathNotice,
                field: .command, kind: .notInstalled
            )
        }
        guard let exe = resolve(probe.executable) else {
            return .failure(
                title: "명령을 실행하지 못했습니다",
                message: "이름과 경로를 확인하세요.",
                field: .command, kind: .notInstalled
            )
        }
        let outcome: CommandOutcome
        do {
            outcome = try CommandRunner.run(
                executable: exe, arguments: probe.arguments,
                environment: CollectorEnvironment.base(), timeout: timeout,
                workingDirectory: CollectorEnvironment.neutralDirectory(),
                cancel: cancel
            )
        } catch {
            return .failure(
                title: "명령을 실행하지 못했습니다",
                message: "이름과 경로를 확인하세요.",
                field: .command, kind: .exitFailure
            )
        }
        if outcome.cancelled { return .stopped }
        // **내장 넷과 같은 함수로 거른다.** 로그인 문구는 그 안에서, 0이 아닌 종료나
        // 빈 출력일 때만 본다. 정상으로 끝난 정상 JSON이 «로그인 필요»로 바뀌지 않게.
        if let kind = failureBeforeParsing(outcome) { return 안내(kind, outcome) }
        do {
            return .success(try CustomUsageParser.parse(json: outcome.stdout, probe: probe))
        } catch let e as CustomProbeError {
            // 파싱이 안 될 때 비로소 로그인 문구를 본다(내장 넷의 failureKind와 같은 차례).
            if looksLikeLoginRequired(outcome) { return 로그인안내 }
            return .failure(title: e.title, message: e.message, field: e.field, kind: .badOutput)
        } catch {
            if looksLikeLoginRequired(outcome) { return 로그인안내 }
            return .failure(title: "시험 실패", message: "결과가 JSON 형식인지 확인하세요",
                            field: nil, kind: .badOutput)
        }
    }

    private static var 로그인안내: Outcome {
        .failure(title: "로그인이 필요합니다", message: "먼저 로그인한 뒤 다시 시험하세요.",
                 field: .command, kind: .needsLogin)
    }

    /// 거른 까닭을 추가 창에 보여 줄 글로 바꾼다.
    private static func 안내(_ kind: FailureKind, _ outcome: CommandOutcome) -> Outcome {
        switch kind {
        case .timedOut:
            return .failure(title: "응답이 없습니다", message: "다시 시험하세요.",
                            field: .command, kind: kind)
        case .needsLogin:
            return 로그인안내
        case .badOutput:
            // 지금은 출력 상한을 넘긴 때뿐이다.
            return .failure(title: "출력이 너무 많습니다",
                            message: "사용량만 JSON 한 덩어리로 내는 명령을 넣으세요.",
                            field: .command, kind: kind)
        case .notInstalled:
            return .failure(title: "명령을 실행하지 못했습니다", message: "이름과 경로를 확인하세요.",
                            field: .command, kind: kind)
        case .exitFailure:
            if outcome.exitCode == 0 {
                return .failure(title: "결과가 비었습니다", message: "결과가 JSON 형식인지 확인하세요",
                                field: .command, kind: kind)
            }
            let code = outcome.exitCode.map { "\($0)" } ?? "알 수 없음"
            return .failure(title: "명령이 실패했습니다",
                            message: "끝난 코드 \(code). 명령과 인수를 확인하세요.",
                            field: .command, kind: kind)
        }
    }

    /// 상대 경로를 거절할 때 보여 줄 글.
    static let relativePathNotice = "명령 이름만 쓰거나 / 또는 ~/로 시작하는 전체 경로를 입력하세요."

    /// `.`, `..`, `./x`, `../x`, `a/b`처럼 «지금 폴더»에 기대는 경로인가.
    /// 켠 자리에 따라 다른 파일이 실행될 수 있어 받지 않는다.
    static func isRelativePath(_ executable: String) -> Bool {
        let name = executable.trimmingCharacters(in: .whitespaces)
        if name == "." || name == ".." { return true }
        return name.contains("/") && !name.hasPrefix("/") && !name.hasPrefix("~/")
    }

    /// 절대 경로면 그대로, `~/`로 시작하면 홈으로 풀고, 이름만 주면 기본 PATH에서 찾는다.
    /// 상대 경로는 찾지 않는다.
    public static func resolve(
        _ executable: String, home: String = CollectorEnvironment.home
    ) -> String? {
        var name = executable.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isRelativePath(name) else { return nil }
        if name.hasPrefix("~/") { name = home + name.dropFirst(1) }
        if name.contains("/") {
            return CollectorEnvironment.isRunnable(name) ? name : nil
        }
        let path = CollectorEnvironment.base()["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let candidate = "\(dir)/\(name)"
            if CollectorEnvironment.isRunnable(candidate) { return candidate }
        }
        return nil
    }
}
