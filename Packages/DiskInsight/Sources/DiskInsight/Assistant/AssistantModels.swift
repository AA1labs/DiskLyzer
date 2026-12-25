import Foundation

public enum Provider: String, CaseIterable, Sendable {
    case claude, codex

    public var label: String { self == .claude ? "Claude" : "Codex" }
}

/// A folder that a local rule flagged, somewhere inside the item asked about.
public struct FlaggedFolder: Sendable {
    let path: String
    let bytes: UInt64
    let category: String?
    let verdict: String

    public init(path: String, bytes: UInt64, category: String?, verdict: String) {
        self.path = path
        self.bytes = bytes
        self.category = category
        self.verdict = verdict
    }
}

public struct FolderFacts: Sendable {
    let path: String
    let isFolder: Bool
    let bytes: UInt64
    let files: Int
    let folders: Int
    let modified: Date?
    let verdict: String?
    let reason: String?
    let children: [(name: String, bytes: UInt64)]
    let flagged: [FlaggedFolder]

    public init(path: String, isFolder: Bool, bytes: UInt64, files: Int, folders: Int, modified: Date?,
                verdict: String?, reason: String?, children: [(name: String, bytes: UInt64)],
                flagged: [FlaggedFolder] = []) {
        self.path = path
        self.isFolder = isFolder
        self.bytes = bytes
        self.files = files
        self.folders = folders
        self.modified = modified
        self.verdict = verdict
        self.reason = reason
        self.children = children
        self.flagged = flagged
    }
}

/// One cache that could be cleaned, as the list knows it. Its location starts at `~`.
public struct CleanFacts: Sendable, Encodable {
    let name, category, location: String
    let bytes: UInt64
    let files: Int
    let modified: Date?
    let localVerdict, localReason: String
    let appIsOpen, ticked: Bool

    public init(name: String, category: String, location: String, bytes: UInt64, files: Int, modified: Date?,
                verdict: String, reason: String, appIsOpen: Bool, ticked: Bool) {
        self.name = name
        self.category = category
        self.location = location
        self.bytes = bytes
        self.files = files
        self.modified = modified
        localVerdict = verdict
        localReason = reason
        self.appIsOpen = appIsOpen
        self.ticked = ticked
    }
}

public struct CleanListFacts: Sendable, Encodable {
    /// Larger ones come first, and no more than this many are sent.
    public static let limit = 60

    let items: [CleanFacts]
    let notListed: Int
    let notListedBytes: UInt64
    let freeBytes: UInt64?

    public init(_ all: [CleanFacts], freeBytes: UInt64?) {
        let sorted = all.sorted { $0.bytes > $1.bytes }
        items = Array(sorted.prefix(Self.limit))
        notListed = sorted.count - items.count
        notListedBytes = sorted.dropFirst(Self.limit).reduce(0) { $0 + $1.bytes }
        self.freeBytes = freeBytes
    }
}

/// A leftover or an old installer, as the list shows it.
public struct FoundFacts: Sendable, Encodable {
    let name, kind, location: String
    let bytes: UInt64
    let files: Int
    let modified, created: Date?
    let labels: [String]
    let ticked: Bool

    public init(name: String, kind: String, location: String, bytes: UInt64, files: Int, modified: Date?,
                created: Date?, labels: [String], ticked: Bool) {
        self.name = name
        self.kind = kind
        self.location = location
        self.bytes = bytes
        self.files = files
        self.modified = modified
        self.created = created
        self.labels = labels
        self.ticked = ticked
    }
}

public struct FoundListFacts: Sendable, Encodable {
    let items: [FoundFacts]
    let notListed: Int
    let notListedBytes: UInt64

    public init(_ all: [FoundFacts]) {
        let sorted = all.sorted { $0.bytes > $1.bytes }
        items = Array(sorted.prefix(CleanListFacts.limit))
        notListed = sorted.count - items.count
        notListedBytes = sorted.dropFirst(CleanListFacts.limit).reduce(0) { $0 + $1.bytes }
    }
}

public struct Exchange: Sendable {
    let question: String
    let answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

public enum QuickQuestion: String, CaseIterable, Sendable {
    case whatIsThis, safeToDelete, whatUsesIt, howToRestore

    public var text: String {
        switch self {
        case .whatIsThis: "What is this?"
        case .safeToDelete: "Is it safe to delete?"
        case .whatUsesIt: "What uses it?"
        case .howToRestore: "How do I get it back if I delete it?"
        }
    }
}

public enum AIOpinion: String, Sendable {
    case safe, checkFirst, keep, unsure

    /// Reads the first line only. An opinion is advice and never changes a local verdict.
    public static func parse(_ answer: String) -> AIOpinion? {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(whereSeparator: \.isNewline).first else { return nil }
        let line = first.lowercased()
            .replacingOccurrences(of: "*", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        switch line {
        case "verdict: safe": return .safe
        case "verdict: check first": return .checkFirst
        case "verdict: keep": return .keep
        case "verdict: unsure": return .unsure
        default: return nil
        }
    }
}

public enum AnswerEvent: Sendable, Equatable { case text(String), finished }

public enum AssistantError: Error, LocalizedError, Equatable {
    case notInstalled(Provider), signedOut(Provider), usageLimit(Provider), timedOut, failed(String)
    case modelRefused(Provider)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let provider):
            "\(provider.label) CLI was not found. Install it, then ask again."
        case .signedOut(let provider):
            "\(provider.label) is signed out. In Terminal, run \(provider == .claude ? "claude /login" : "codex login"), then ask again."
        case .usageLimit(let provider):
            "\(provider.label) has reached its usage limit. Try again later or switch provider."
        case .timedOut:
            "The assistant stopped responding. Try asking again."
        case .failed(let message):
            "The assistant failed: \(message)"
        case .modelRefused(let provider):
            "\(provider.label) could not use this model. Choose another one."
        }
    }

    private static let signInMarkers = [
        "not logged in", "please run /login", "codex login", "invalid api key", "authentication_error",
        "authentication_failed", "unauthorized", "oauth token has expired", "please log in",
    ]
    private static let limitMarkers = [
        "usage limit", "rate limit", "rate_limit", "too many requests", "quota", "hit your limit",
        "limit reached", "session limit", "weekly limit",
    ]

    /// Each names the model itself, so that no other error is taken for this one.
    private static let modelMarkers = [
        "issue with the selected model", "model_not_found", "model is not supported",
    ]

    /// Turns a CLI's own error text into the matching case.
    static func classify(_ message: String, provider: Provider, choseModel: Bool = false) -> AssistantError {
        let lowered = message.lowercased()
        if signInMarkers.contains(where: lowered.contains) { return .signedOut(provider) }
        if limitMarkers.contains(where: lowered.contains) { return .usageLimit(provider) }
        if choseModel && modelMarkers.contains(where: lowered.contains) { return .modelRefused(provider) }
        return .failed(String(message.suffix(600)))
    }
}
