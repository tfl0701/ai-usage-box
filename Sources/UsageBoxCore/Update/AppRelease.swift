import Foundation

public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]

    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let parts = pieces.compactMap { piece -> Int? in
            guard (1...6).contains(piece.count), piece.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(piece)
        }
        guard pieces.count == 3, parts.count == 3 else { return nil }
        self.parts = parts
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

public struct AppRelease: Equatable, Sendable {
    public static let latestURL = URL(string: "https://api.github.com/repos/tfl0701/ai-usage-box/releases/latest")!
    static let largestSize = 100 << 20

    public var version: AppVersion
    public var size: Int
    public var sha256: String

    public var archiveName: String { "ai-usage-box-\(version)-macos.zip" }

    public var archiveURL: URL {
        URL(string: "https://github.com/tfl0701/ai-usage-box/releases/download/v\(version)/\(archiveName)")!
    }

    private struct Answer: Decodable {
        struct Asset: Decodable {
            var name: String
            var size: Int
            var digest: String?
            var state: String
        }
        var tagName: String
        var draft: Bool
        var prerelease: Bool
        var assets: [Asset]
    }

    init(version: AppVersion, size: Int, sha256: String) {
        self.version = version
        self.size = size
        self.sha256 = sha256
    }

    public init?(answer: Data) {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let answer = try? decoder.decode(Answer.self, from: answer), !answer.draft, !answer.prerelease,
              answer.tagName.hasPrefix("v"), let version = AppVersion(String(answer.tagName.dropFirst())) else { return nil }
        self.init(version: version, size: 0, sha256: "")
        let prefix = "sha256:"
        guard let asset = answer.assets.first(where: { $0.name == archiveName }), asset.state == "uploaded",
              (1...Self.largestSize).contains(asset.size), let digest = asset.digest, digest.hasPrefix(prefix),
              digest.count == prefix.count + 64 else { return nil }
        size = asset.size
        sha256 = String(digest.dropFirst(prefix.count)).lowercased()
    }
}
