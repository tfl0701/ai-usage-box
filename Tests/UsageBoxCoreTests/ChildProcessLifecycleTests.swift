import XCTest
@testable import UsageBoxCore

/// 가짜 명령으로 자식 프로세스 다루기를 시험한다.
/// 시험이 끝날 때 남은 프로세스가 0인지 표식으로 센다.
final class ChildProcessLifecycleTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usagebox-child-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 표식을 인수로 받는 셸 스크립트를 만든다. 그 표식으로 남은 프로세스를 센다.
    private func script(_ body: String) throws -> String {
        let path = folder.appendingPathComponent("fake.sh").path
        try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    /// 표식이 든 프로세스 수.
    ///
    /// 세는 명령 자신이 걸리지 않게 첫 글자를 대괄호로 싼다. 찾을 프로세스의
    /// 글자와는 맞고, 대괄호가 그대로 든 pgrep 명령줄과는 안 맞는다.
    private func living(_ mark: String) -> Int {
        let pattern = "[\(mark.prefix(1))]\(mark.dropFirst())"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "pgrep -f '\(pattern)' | wc -l"]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let n = Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return n
    }

    private func env() -> [String: String] { ["PATH": "/usr/bin:/bin", "HOME": folder.path] }

    // MARK: - 취소

    /// 취소하면 그 자리에서 끝나고 자식도 남지 않는다.
    /// 고치기 전에는 손잡이가 없어 시간 제한까지 계속 돌았다.
    func test취소하면자식이바로끝난다() throws {
        let mark = "usagebox-cancel-\(UUID().uuidString)"
        let exe = try script("sleep 30")
        let cancel = CommandCancel()

        var outcome: CommandOutcome?
        let done = expectation(description: "끝남")
        DispatchQueue.global().async {
            outcome = try? CommandRunner.run(
                executable: exe, arguments: [mark], environment: self.env(), timeout: 30, cancel: cancel
            )
            done.fulfill()
        }
        // 자식이 뜰 틈을 준다.
        let started = Date()
        while living(mark) == 0, Date().timeIntervalSince(started) < 3 { usleep(50_000) }
        XCTAssertGreaterThan(living(mark), 0, "자식이 떠야 한다")

        cancel.cancel()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(outcome?.cancelled, true, "취소로 끝나야 한다")
        XCTAssertEqual(outcome?.timedOut, false, "시간 초과가 아니다")
        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "시간 제한까지 기다리면 안 된다")
        XCTAssertEqual(living(mark), 0, "남은 프로세스가 없어야 한다")
    }

    /// 띄우기 전에 취소돼 있으면 아예 돌리지 않는다.
    func test이미취소됐으면띄우지않는다() throws {
        let mark = "usagebox-pre-\(UUID().uuidString)"
        let exe = try script("sleep 30")
        let cancel = CommandCancel()
        cancel.cancel()
        let outcome = try CommandRunner.run(
            executable: exe, arguments: [mark], environment: env(), timeout: 30, cancel: cancel
        )
        XCTAssertTrue(outcome.cancelled)
        XCTAssertEqual(living(mark), 0)
    }

    // MARK: - 출력 상한

    /// 끝없이 쏟아내는 명령은 상한에서 끊고 실패로 돌려준다.
    func test출력이상한을넘으면끊고실패로친다() throws {
        let mark = "usagebox-flood-\(UUID().uuidString)"
        // 4MB보다 넉넉히 많이 쏟아낸다.
        let exe = try script("head -c 12000000 /dev/zero | tr '\\0' 'a'")
        let started = Date()
        let outcome = try CommandRunner.run(
            executable: exe, arguments: [mark], environment: env(), timeout: 30
        )
        XCTAssertTrue(outcome.overflowed, "상한을 넘겼다고 알려야 한다")
        XCTAssertFalse(outcome.timedOut)
        XCTAssertLessThanOrEqual(outcome.stdout.count, ChildProcess.maxStdoutBytes, "상한까지만 쌓는다")
        XCTAssertLessThan(Date().timeIntervalSince(started), 25, "시간 제한까지 끌지 않는다")
        XCTAssertEqual(living(mark), 0, "남은 프로세스가 없어야 한다")
    }

    // MARK: - 파이프를 먼저 닫는 자식

    /// 파이프를 닫고 안 끝나는 자식을 그냥 두지 않는다.
    /// 고치기 전에는 exitCode -1로 돌아가며 자식이 그대로 살아 있었다.
    func test파이프를닫고안끝나는자식을끝낸다() throws {
        let mark = "usagebox-eof-\(UUID().uuidString)"
        let exe = try script("exec 1>&- 2>&-; sleep 20")
        let started = Date()
        let outcome = try CommandRunner.run(
            executable: exe, arguments: [mark], environment: env(), timeout: 25
        )
        XCTAssertFalse(outcome.timedOut, "시간 초과로 치지 않는다")
        XCTAssertNotEqual(outcome.exitCode, 0, "정상 종료로 치지 않는다")
        XCTAssertLessThan(Date().timeIntervalSince(started), 15, "2초 유예만 기다린다")
        XCTAssertEqual(living(mark), 0, "자식을 끝내고 거둬야 한다")
    }

    /// 제대로 끝나는 명령은 종료 코드와 출력을 그대로 돌려준다.
    func test정상종료는그대로돌려준다() throws {
        let exe = try script("echo hello; exit 0")
        let outcome = try CommandRunner.run(
            executable: exe, arguments: [], environment: env(), timeout: 10
        )
        XCTAssertEqual(outcome.exitCode, 0)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(String(decoding: outcome.stdout, as: UTF8.self), "hello\n")
    }

    // MARK: - 취소와 정상 종료가 겹칠 때

    /// 취소는 **표시만** 켜므로 부른 쪽을 붙잡지 않는다.
    ///
    /// 고치기 전에는 `cancel()`이 그 자리에서 그룹을 끝내고 거뒀다. SIGTERM을 무시하는
    /// 자식이면 1초 기다리고 SIGKILL, 다시 2초까지 기다려 메인 스레드가 그만큼 멈췄다.
    func test취소는부른쪽을붙잡지않는다() throws {
        let mark = "usagebox-nonblock-\(UUID().uuidString)"
        // TERM을 무시한다. 옛 판이라면 cancel()이 몇 초를 끈다.
        let exe = try script("trap '' TERM; sleep 30")
        let cancel = CommandCancel()
        let done = expectation(description: "끝남")
        DispatchQueue.global().async {
            _ = try? CommandRunner.run(
                executable: exe, arguments: [mark], environment: self.env(), timeout: 30, cancel: cancel
            )
            done.fulfill()
        }
        let started = Date()
        while living(mark) == 0, Date().timeIntervalSince(started) < 3 { usleep(50_000) }
        XCTAssertGreaterThan(living(mark), 0, "자식이 떠야 한다")

        let t0 = Date()
        cancel.cancel()
        let took = Date().timeIntervalSince(t0)
        XCTAssertLessThan(took, 0.05, "cancel()은 바로 돌아와야 한다(\(took)초 걸림)")

        wait(for: [done], timeout: 10)
        XCTAssertEqual(living(mark), 0, "작업 스레드가 그룹째 끝내야 한다")
    }

    /// 취소와 정상 종료가 겹치는 상황을 수백 번 돌린다.
    ///
    /// 남는 프로세스가 없고, `cancel()`은 늘 바로 돌아와야 한다.
    /// (고치기 전에는 두 스레드가 같은 `reaped`·`exitStatus`를 자물쇠 없이 건드렸다.
    ///  `swift test --sanitize=thread`로 그 경합을 본다.)
    func test취소와정상종료가겹쳐도남지않는다() throws {
        let mark = "usagebox-race-\(UUID().uuidString)"
        let exe = try script("echo '{\"weekly\":1}'")
        let rounds = 300
        var worst: TimeInterval = 0

        for _ in 0..<rounds {
            let cancel = CommandCancel()
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                _ = try? CommandRunner.run(
                    executable: exe, arguments: [mark], environment: self.env(), timeout: 5, cancel: cancel
                )
                done.signal()
            }
            // 자식이 뜨고 바로 끝나는 그 틈에 취소를 겹친다.
            usleep(UInt32.random(in: 0...2000))
            let t0 = Date()
            cancel.cancel()
            worst = max(worst, Date().timeIntervalSince(t0))
            XCTAssertEqual(done.wait(timeout: .now() + 10), .success, "회차가 끝나야 한다")
        }

        XCTAssertLessThan(worst, 0.05, "cancel()이 가장 오래 걸린 때도 50ms 미만이어야 한다")
        XCTAssertEqual(LiveChildren.count, 0, "거두지 않은 자식이 남으면 안 된다")
        XCTAssertEqual(living(mark), 0, "\(rounds)회를 돌고도 남은 프로세스가 없어야 한다")
    }

    // MARK: - stderr 상한

    /// **stderr가 상한을 넘겨도 실패가 아니다.** 경고를 쏟는 정상 명령이 있다.
    ///
    /// 고치기 전에는 stderr 상한(64KB)도 overflowed로 쳐서, 정상으로 끝난 정상 JSON이
    /// «출력이 너무 많습니다»가 됐다.
    func teststderr가많아도실패가아니다() throws {
        let mark = "usagebox-noisy-\(UUID().uuidString)"
        // 경고 200KB를 stderr로 쏟고, stdout으로는 제대로 된 JSON 한 줄만 낸다.
        let exe = try script(
            "head -c 200000 /dev/zero | tr '\\0' 'w' 1>&2; echo '{\"weekly\":42}'"
        )
        let outcome = try CommandRunner.run(
            executable: exe, arguments: [mark], environment: env(), timeout: 20
        )
        XCTAssertFalse(outcome.overflowed, "stderr가 많다고 실패로 치면 안 된다")
        XCTAssertEqual(outcome.exitCode, 0)
        XCTAssertTrue(outcome.succeeded, "정상으로 끝난 회차다")
        XCTAssertEqual(String(decoding: outcome.stdout, as: UTF8.self), "{\"weekly\":42}\n")
        XCTAssertLessThanOrEqual(outcome.stderr.count, 64 * 1024, "stderr는 앞부분만 둔다")
        XCTAssertEqual(living(mark), 0)
    }

    // MARK: - 앱이 끝날 때

    /// 앱이 끝날 때 아직 조회 중이던 자식을 그룹째 정리한다.
    ///
    /// 고치기 전에는 떠 있는 자식을 아무도 몰라서, 앱을 끈 뒤에도 조회 명령이
    /// 제 시간 제한(최대 45초)까지 남아 돌았다.
    func test앱이끝날때남은자식을정리한다() throws {
        let mark = "usagebox-quit-\(UUID().uuidString)"
        let exe = try script("sleep 30")
        let done = expectation(description: "끝남")
        DispatchQueue.global().async {
            _ = try? CommandRunner.run(
                executable: exe, arguments: [mark], environment: self.env(), timeout: 30
            )
            done.fulfill()
        }
        let started = Date()
        while living(mark) == 0, Date().timeIntervalSince(started) < 3 { usleep(50_000) }
        XCTAssertGreaterThan(living(mark), 0, "자식이 떠야 한다")

        LiveChildren.terminateAll()

        wait(for: [done], timeout: 10)
        XCTAssertEqual(living(mark), 0, "앱이 끝날 때 남은 자식이 없어야 한다")
        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "시간 제한까지 기다리면 안 된다")
    }
}
