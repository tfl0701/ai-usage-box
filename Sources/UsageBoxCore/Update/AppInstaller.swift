import CryptoKit
import Darwin
import Foundation
import Security

public enum AppInstallProblem: Error, Equatable {
    case wrongArchive
    case cannotUnpack
    case wrongApp
    case needsNewerSystem
    case brokenSignature
    case doesNotRun
    case cannotReplace
    case cannotRelaunch
}

public struct PreparedApp: Sendable {
    let app: URL
    let folder: URL

    public func discard() { try? FileManager.default.removeItem(at: folder) }
}

public struct AppInstaller: Sendable {
    let app: URL
    let bundleID: String

    public init(app: URL, bundleID: String) {
        self.app = app
        self.bundleID = bundleID
    }

    public static func canReplace(_ app: URL, home: String = NSHomeDirectory()) -> Bool {
        let folder = app.deletingLastPathComponent().path
        return app.pathExtension == "app" && ["/Applications", home + "/Applications"].contains(folder)
            && !isLink(app) && FileManager.default.isWritableFile(atPath: folder)
    }

    public func prepare(_ release: AppRelease, archive: Data) throws -> PreparedApp {
        let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard archive.count == release.size, digest == release.sha256 else { throw AppInstallProblem.wrongArchive }
        guard let folder = try? FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true
        ) else { throw AppInstallProblem.cannotReplace }
        do {
            let new = try unpack(archive, in: folder)
            try check(new, version: release.version)
            return PreparedApp(app: new, folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    public func replace(with prepared: PreparedApp) throws {
        defer { prepared.discard() }
        guard swap(prepared.app) else { throw AppInstallProblem.cannotReplace }
        guard Self.isSigned(app) else {
            _ = swap(prepared.app)
            throw AppInstallProblem.brokenSignature
        }
    }

    public func relaunch(after pid: pid_t = getpid()) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", #"n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.2; n=$((n+1)); done; exec /usr/bin/open -g "$2""#,
            "sh", String(pid), app.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { throw AppInstallProblem.cannotRelaunch }
    }

    private func unpack(_ archive: Data, in folder: URL) throws -> URL {
        let zip = folder.appendingPathComponent("new.zip"), out = folder.appendingPathComponent("new")
        guard (try? archive.write(to: zip)) != nil,
              Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], seconds: 60) == 0,
              let found = try? FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil),
              found.count == 1, found[0].pathExtension == "app", !Self.isLink(found[0])
        else { throw AppInstallProblem.cannotUnpack }
        return found[0]
    }

    private func check(_ new: URL, version: AppVersion) throws {
        guard let data = try? Data(contentsOf: new.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == version.description,
              let program = info["CFBundleExecutable"] as? String, !program.contains("/")
        else { throw AppInstallProblem.wrongApp }
        guard let system = info["LSMinimumSystemVersion"] as? String, Self.systemIsAtLeast(system) else {
            throw AppInstallProblem.needsNewerSystem
        }
        guard Self.isSigned(new) else { throw AppInstallProblem.brokenSignature }
        let path = new.appendingPathComponent("Contents/MacOS/\(program)").path
        guard Self.run(path, ["--help"], seconds: 30) == 0 else { throw AppInstallProblem.doesNotRun }
    }

    private func swap(_ other: URL) -> Bool {
        renamex_np(other.path, app.path, UInt32(RENAME_SWAP)) == 0
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func systemIsAtLeast(_ text: String) -> Bool {
        let parts = text.split(separator: ".").map { Int($0) }
        guard (1...3).contains(parts.count), !parts.contains(nil) else { return false }
        let numbers = parts.compactMap { $0 } + [0, 0]
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: numbers[0], minorVersion: numbers[1], patchVersion: numbers[2]))
    }

    private static func isSigned(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    private static func run(_ path: String, _ arguments: [String], seconds: TimeInterval) -> Int32? {
        let process = Process(), done = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard done.wait(timeout: .now() + seconds) == .success else {
            kill(process.processIdentifier, SIGKILL)
            return nil
        }
        return process.terminationReason == .exit ? process.terminationStatus : nil
    }
}
