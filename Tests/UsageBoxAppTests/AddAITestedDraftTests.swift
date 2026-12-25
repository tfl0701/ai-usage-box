import XCTest
@testable import UsageBoxApp
@testable import UsageBoxCore

/// 시험한 초안만 저장되는지. 창은 띄우지 않고, 가짜 명령만 돌린다.
@MainActor
final class AddAITestedDraftTests: XCTestCase {
    private var script: URL!

    override func setUp() async throws {
        script = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("usage-box-draft-\(UUID().uuidString).sh")
        try "#!/bin/sh\nsleep 0.3\necho '{\"used\":21}'\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: script) }

    private func model() -> AddAIModel {
        let m = AddAIModel(isNameTaken: { _ in false })
        m.draft.name = "나래"
        m.draft.command = script.path
        m.draft.weeklyPercentPath = "used"
        return m
    }

    private func 끝날때까지(_ m: AddAIModel) async throws {
        for _ in 0..<500 where m.state.isRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(m.state.isRunning)
    }

    func test시험한초안은저장된다() async throws {
        let m = model()
        var saved: [UsageItem] = []
        m.onAdd = { item, _ in saved.append(item) }
        m.test()
        try await 끝날때까지(m)
        XCTAssertTrue(m.state.canSave)
        m.save()
        XCTAssertEqual(saved.map(\.probe?.executable), [script.path])
    }

    func test시험하는사이바뀐초안은저장되지않는다() async throws {
        let m = model()
        var saved: [UsageItem] = []
        m.onAdd = { item, _ in saved.append(item) }
        m.test()
        XCTAssertTrue(m.state.isRunning)
        m.draft.command = "/bin/echo other"
        try await 끝날때까지(m)
        XCTAssertEqual(m.state, .idle, "바뀐 초안은 다시 시험해야 한다")
        m.save()
        XCTAssertTrue(saved.isEmpty, "시험하지 않은 명령이 저장되면 안 된다")
    }
}
