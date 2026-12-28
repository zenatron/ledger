import Foundation

/// What Harmony's two calls say and hear. Everything past `intent` and `answer`
/// is optional, and one part that can't be read is left out rather than losing
/// the whole answer: the app has to work with older and newer servers.
nonisolated struct HarmonyReply: Decodable, Sendable {
    struct Detail: Decodable, Sendable {
        let label: String
        let amountMinor: String
    }

    /// Something looked up on the way to the answer.
    struct Source: Decodable, Sendable {
        let label: String
    }

    let intent: String
    let answer: String
    let detail: [Detail]?
    let describe: String?
    let propose: HarmonyProposal?
    /// Changes got ready, each waiting to be confirmed on its own.
    let actions: [HarmonyAction]
    let sources: [Source]
    let via: String?
    /// Where an executed change can be seen.
    let target: String?
    let isError: Bool

    private enum Keys: String, CodingKey {
        case intent, answer, detail, describe, propose, actions, sources, via, target, isError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        intent = try c.decode(String.self, forKey: .intent)
        answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        detail = try? c.decodeIfPresent([Detail].self, forKey: .detail)
        describe = try? c.decodeIfPresent(String.self, forKey: .describe)
        propose = try? c.decodeIfPresent(HarmonyProposal.self, forKey: .propose)
        actions = (try? c.decodeIfPresent([Lossy<HarmonyAction>].self, forKey: .actions))?.compactMap(\.value) ?? []
        sources = (try? c.decodeIfPresent([Lossy<Source>].self, forKey: .sources))?.compactMap(\.value) ?? []
        via = try? c.decodeIfPresent(String.self, forKey: .via)
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        isError = (try? c.decodeIfPresent(Bool.self, forKey: .isError)) ?? false
    }
}

nonisolated private struct Lossy<T: Decodable & Sendable>: Decodable, Sendable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// A change waiting for a yes. The words are the server's, worked out from
/// `args`; `args` goes back exactly as it came.
nonisolated struct HarmonyAction: Decodable, Sendable {
    struct Line: Decodable, Sendable {
        let label: String
        let value: String
    }

    let tool: String
    let args: [String: JSONValue]
    let title: String
    let lines: [Line]
    let destructive: Bool
    let confirmLabel: String

    private enum Keys: String, CodingKey { case tool, args, title, lines, destructive, confirmLabel }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        // Without these there is nothing to run, or nothing to show for it.
        tool = try c.decode(String.self, forKey: .tool)
        args = try c.decode([String: JSONValue].self, forKey: .args)
        title = try c.decode(String.self, forKey: .title)
        lines = try c.decodeIfPresent([Line].self, forKey: .lines) ?? []
        destructive = try c.decodeIfPresent(Bool.self, forKey: .destructive) ?? false
        confirmLabel = try c.decodeIfPresent(String.self, forKey: .confirmLabel) ?? "Confirm"
    }
}

/// An older kind of proposal, kept whole so it goes back exactly as it came.
nonisolated struct HarmonyProposal: Codable, Sendable {
    let intent: String
    let target: String?
    private let raw: [String: JSONValue]

    init(from decoder: Decoder) throws {
        raw = try [String: JSONValue](from: decoder)
        intent = raw["intent"]?.string ?? ""
        target = raw["target"]?.string
    }

    func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }
}

nonisolated struct HarmonyQuestion: Encodable, Sendable {
    struct Said: Encodable, Sendable {
        let role: String
        let text: String
    }
    let query: String
    let history: [Said]
}

nonisolated struct HarmonyConfirmation: Encodable, Sendable {
    struct Call: Encodable, Sendable {
        var intent = "tool"
        let tool: String
        let args: [String: JSONValue]
    }
    let proposal: Call
}

/// Any JSON, with whole numbers kept whole.
nonisolated enum JSONValue: Codable, Sendable, Equatable {
    case string(String), int(Int), double(Double), bool(Bool), null
    case array([JSONValue]), object([String: JSONValue])

    var string: String? { if case .string(let s) = self { s } else { nil } }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Int.self) { self = .int(n) }
        else if let n = try? c.decode(Double.self) { self = .double(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .int(let n): try c.encode(n)
        case .double(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}
