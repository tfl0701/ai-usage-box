import Foundation

enum GrokBotRecord: Equatable {
    static let folder = "Library/Application Support/Grok Bot/sand-client-persistence"
    static let headLength = 4096

    enum Kind: Equatable {
        case names
        case talk(bot: String)
        case other
    }

    case names([String: String])
    case talk(bot: String, requests: [String: TimeInterval])
    case other

    private struct Stored<Value: Decodable>: Decodable { var value: Value }

    private struct Roster: Decodable {
        struct Bot: Decodable {
            var id: String
            var name: String?
        }
        var rows: [Bot]
    }

    private struct Talk: Decodable {
        struct Entry: Decodable {
            var requestId: String?
            var timestampMs: Double?
        }
        var entries: [Entry]
    }

    static func kind(head: Data) -> Kind {
        guard let end = head.firstIndex(of: 0x0A),
              let key = try? JSONDecoder().decode(String.self, from: head[..<end]) else { return .other }
        if key.hasSuffix(".roster.last-roster") { return .names }
        guard let mark = key.range(of: ".transcript.replicas."), mark.upperBound < key.endIndex else { return .other }
        return .talk(bot: String(key[mark.upperBound...]))
    }

    init?(_ data: Data) {
        guard let end = data.firstIndex(of: 0x0A) else { return nil }
        let body = data[data.index(after: end)...]
        switch Self.kind(head: data) {
        case .other:
            self = .other
        case .names:
            guard let stored = try? JSONDecoder().decode(Stored<Roster>.self, from: body) else { return nil }
            self = .names(Dictionary(stored.value.rows.map { ($0.id, TaskName.clean($0.name ?? "")) }) { $1 })
        case .talk(let bot):
            guard let stored = try? JSONDecoder().decode(Stored<Talk>.self, from: body) else { return nil }
            var requests: [String: TimeInterval] = [:]
            for entry in stored.value.entries {
                guard let id = entry.requestId, let at = entry.timestampMs, at.isFinite else { continue }
                requests[id] = max(requests[id] ?? 0, at / 1000)
            }
            self = .talk(bot: bot, requests: requests)
        }
    }

    static func tasks(_ records: [GrokBotRecord], since cutoff: TimeInterval) -> [TaskAmount] {
        var names: [String: String] = [:]
        var requests: [String: [String: TimeInterval]] = [:]
        for record in records {
            switch record {
            case .names(let found): names.merge(found) { $1.isEmpty ? $0 : $1 }
            case .talk(let bot, let found):
                requests[bot, default: [:]].merge(found.filter { $0.value > cutoff }, uniquingKeysWith: max)
            case .other: break
            }
        }
        return requests.compactMap { bot, found in
            guard let last = found.values.max() else { return nil }
            let name = names[bot] ?? ""
            return TaskAmount(key: "bot/\(bot)", name: name.isEmpty ? "이름 없는 봇" : name,
                              amount: Double(found.count), lastUsed: last)
        }
    }
}
