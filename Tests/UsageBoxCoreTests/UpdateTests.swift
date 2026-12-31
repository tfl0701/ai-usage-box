import CryptoKit
import XCTest
@testable import UsageBoxCore

final class AppReleaseTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)

    private func answer(
        tag: String = "v1.2.0", draft: Bool = false, prerelease: Bool = false, name: String = "ai-usage-box-1.2.0-macos.zip",
        size: Int = 10, digest: String? = nil, state: String = "uploaded"
    ) throws -> Data {
        let asset: [String: Any] = ["name": name, "size": size, "digest": digest ?? "sha256:\(self.digest)", "state": state]
        return try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": [asset],
        ])
    }

    func test버전은숫자로비교한다() throws {
        let old = try XCTUnwrap(AppVersion("1.0.9")), new = try XCTUnwrap(AppVersion("1.0.10"))
        XCTAssertTrue(old < new)
        XCTAssertFalse(new < new)
        XCTAssertEqual(new.description, "1.0.10")
        for wrong in ["", "1.0", "1.0.0.0", "1..0", "1.0.x", "1.0.-1", "1.0.٣", "1.0.1234567", "../1.0.0"] {
            XCTAssertNil(AppVersion(wrong), wrong)
        }
    }

    func test올라온새버전을읽는다() throws {
        let release = try XCTUnwrap(AppRelease(answer: answer()))
        XCTAssertEqual(release.version.description, "1.2.0")
        XCTAssertEqual(release.size, 10)
        XCTAssertEqual(release.sha256, digest)
        XCTAssertEqual(
            release.archiveURL.absoluteString,
            "https://github.com/tfl0701/ai-usage-box/releases/download/v1.2.0/ai-usage-box-1.2.0-macos.zip")
    }

    func test확인할수없는답은쓰지않는다() throws {
        XCTAssertNil(AppRelease(answer: Data("{}".utf8)))
        XCTAssertNil(AppRelease(answer: try answer(tag: "1.2.0")))
        XCTAssertNil(AppRelease(answer: try answer(draft: true)))
        XCTAssertNil(AppRelease(answer: try answer(prerelease: true)))
        XCTAssertNil(AppRelease(answer: try answer(name: "ai-usage-box-1.1.0-macos.zip")))
        XCTAssertNil(AppRelease(answer: try answer(size: 0)))
        XCTAssertNil(AppRelease(answer: try answer(size: AppRelease.largestSize + 1)))
        XCTAssertNil(AppRelease(answer: try answer(digest: "md5:\(digest)")))
        XCTAssertNil(AppRelease(answer: try answer(digest: "sha256:abc")))
        XCTAssertNil(AppRelease(answer: try answer(state: "starter")))
    }
}

final class AppInstallerTests: XCTestCase {
    private let id = "io.example.updatetest"
    private var folder: URL!
    private var installed: URL!
    private var installer: AppInstaller!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)")
        installed = try makeApp(in: "installed", version: "1.0.0")
        installer = AppInstaller(app: installed, bundleID: id)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, path)
    }

    private func makeApp(
        in name: String, version: String, id: String? = nil, exits: Int = 0, system: String = "14.0", signs: Bool = true
    ) throws -> URL {
        let app = folder.appendingPathComponent("\(name)/시험.app"), programs = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("\(name).c")
        try Data("int main(void) { return \(exits); }".utf8).write(to: source)
        try run("/usr/bin/cc", [source.path, "-o", programs.appendingPathComponent("Test").path])
        let info: [String: Any] = [
            "CFBundleIdentifier": id ?? self.id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Test",
            "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": system,
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        if signs { try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path]) }
        return app
    }

    private func pack(_ app: URL) throws -> Data {
        let zip = folder.appendingPathComponent("\(UUID().uuidString).zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        return try Data(contentsOf: zip)
    }

    private func release(_ archive: Data, version: String = "1.1.0") throws -> AppRelease {
        let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        return AppRelease(version: try XCTUnwrap(AppVersion(version)), size: archive.count, sha256: digest)
    }

    private func installedVersion() throws -> String? {
        let data = try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))
        return (try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
    }

    private func assertRefuses(_ app: URL, _ problem: AppInstallProblem) throws {
        let archive = try pack(app)
        XCTAssertThrowsError(try installer.prepare(release(archive), archive: archive)) {
            XCTAssertEqual($0 as? AppInstallProblem, problem)
        }
        XCTAssertEqual(try installedVersion(), "1.0.0")
    }

    func test확인한새버전으로바꾸고임시폴더를치운다() throws {
        let archive = try pack(makeApp(in: "new", version: "1.1.0"))
        let prepared = try installer.prepare(release(archive), archive: archive)
        XCTAssertEqual(try installedVersion(), "1.0.0")
        try installer.replace(with: prepared)
        XCTAssertEqual(try installedVersion(), "1.1.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.folder.path))
    }

    func test받은파일이다르면풀지않는다() throws {
        let archive = try pack(makeApp(in: "new", version: "1.1.0")), expected = try release(archive)
        var changed = archive
        changed[changed.count / 2] ^= 1
        for wrong in [changed, archive + Data([0]), Data()] {
            XCTAssertThrowsError(try installer.prepare(expected, archive: wrong)) {
                XCTAssertEqual($0 as? AppInstallProblem, .wrongArchive)
            }
        }
        XCTAssertEqual(try installedVersion(), "1.0.0")
    }

    func test다른앱이나다른버전은거절한다() throws {
        try assertRefuses(makeApp(in: "other", version: "1.1.0", id: "io.example.other"), .wrongApp)
        try assertRefuses(makeApp(in: "old", version: "0.9.0"), .wrongApp)
    }

    func test서명이깨졌거나없으면거절한다() throws {
        let broken = try makeApp(in: "broken", version: "1.1.0")
        try FileManager.default.createDirectory(at: broken.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try Data("끼워 넣은 것".utf8).write(to: broken.appendingPathComponent("Contents/Resources/extra"))
        try assertRefuses(broken, .brokenSignature)
        try assertRefuses(makeApp(in: "unsigned", version: "1.1.0", signs: false), .brokenSignature)
    }

    func test이맥에서돌지않으면거절한다() throws {
        try assertRefuses(makeApp(in: "crash", version: "1.1.0", exits: 3), .doesNotRun)
        try assertRefuses(makeApp(in: "future", version: "1.1.0", system: "99.0"), .needsNewerSystem)
    }

    func test압축이아니면거절한다() throws {
        let archive = Data("압축 아님".utf8)
        XCTAssertThrowsError(try installer.prepare(release(archive), archive: archive)) {
            XCTAssertEqual($0 as? AppInstallProblem, .cannotUnpack)
        }
    }

    func test응용프로그램폴더의앱만바꾼다() throws {
        let home = folder.path, applications = folder.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        let app = applications.appendingPathComponent("시험.app"), link = applications.appendingPathComponent("링크.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        XCTAssertTrue(AppInstaller.canReplace(app, home: home))
        XCTAssertFalse(AppInstaller.canReplace(link, home: home))
        XCTAssertFalse(AppInstaller.canReplace(installed, home: home))
        XCTAssertFalse(AppInstaller.canReplace(applications, home: home))
    }

    func test시스템버전을견준다() {
        XCTAssertTrue(AppInstaller.systemIsAtLeast("14"))
        XCTAssertTrue(AppInstaller.systemIsAtLeast("14.0.1"))
        for wrong in ["", "99.0", "x", "14.x", "1.2.3.4"] { XCTAssertFalse(AppInstaller.systemIsAtLeast(wrong), wrong) }
    }
}
