import Darwin
import XCTest
@testable import UsageBoxCore

/// 끝내는 신호와 열린 파일(fd)을 안전하게 다루는지.
final class ChildProcessSafetyTests: XCTestCase {

    /// 신호를 보내는 동안에는 다른 스레드가 자식을 거둘 수 없어야 한다.
    /// 거두고 나면 그 번호가 다른 프로세스에 다시 쓰일 수 있다.
    func test신호를보내는동안거두지못한다() throws {
        let child = try ChildProcess(executable: "/bin/sleep", arguments: ["0"],
                                     environment: [:], pipeStdin: false)
        defer { child.finishOrTerminate(); child.closeReaders() }
        usleep(200_000)   // 이미 끝나서 바로 거둘 수 있는 상태로 만든다

        let 거둠 = DispatchSemaphore(value: 0)
        var 본것 = false
        LiveChildren.terminateAll { pid in
            guard pid == child.pid else { return }
            본것 = true
            Thread.detachNewThread {
                _ = child.pollExit()
                거둠.signal()
            }
            XCTAssertEqual(거둠.wait(timeout: .now() + 0.3), .timedOut, "신호를 보내는 사이에 거뒀다")
        }
        XCTAssertTrue(본것)
        XCTAssertEqual(거둠.wait(timeout: .now() + 2), .success)
    }

    /// 파이프를 여는 도중 실패해도 그때까지 연 것을 남기지 않는다.
    func test여는도중실패하면열린것을모두닫는다() throws {
        var 원래 = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_NOFILE, &원래), 0)

        func 비었나(_ fd: Int32) -> Bool { fcntl(fd, F_GETFD) == -1 }
        func 열린수() -> Int { (0..<Int32(1024)).filter { !비었나($0) }.count }

        for pipeStdin in [true, false] {
            // 새로 열 수 있는 수를 0~4개로 줄여, 여는 차례마다 한 번씩 실패하게 한다.
            for 여유 in 0...4 {
                let 전 = 열린수()
                var 끝: Int32 = 0, 빈것 = 0
                while 빈것 < 여유 || !비었나(끝) { if 비었나(끝) { 빈것 += 1 }; 끝 += 1 }
                var 좁게 = 원래
                좁게.rlim_cur = rlim_t(끝)
                XCTAssertEqual(setrlimit(RLIMIT_NOFILE, &좁게), 0)
                let result = Result {
                    try ChildProcess(executable: "/bin/echo", arguments: [], environment: [:], pipeStdin: pipeStdin)
                }
                XCTAssertEqual(setrlimit(RLIMIT_NOFILE, &원래), 0)
                if case .success(let child) = result {
                    child.finishOrTerminate(); child.closeReaders()
                    XCTFail("여유 \(여유)개로는 실패해야 한다")
                }
                XCTAssertEqual(열린수(), 전, "stdin \(pipeStdin), 여유 \(여유): 열린 것이 남았다")
            }
        }
    }
}
