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

    /// Turns a CLI's own error text into the matching case.
    static func classify(_ message: String, provider: Provider) -> AssistantError {
        let lowered = message.lowercased()
        if signInMarkers.contains(where: lowered.contains) { return .signedOut(provider) }
        if limitMarkers.contains(where: lowered.contains) { return .usageLimit(provider) }
        return .failed(String(message.suffix(600)))
    }
}
