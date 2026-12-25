import Foundation

public enum FoundKind: Sendable, Hashable {
    case related(RelatedKind)
    case installer
}

/// Something offered for the Trash by the Leftovers or Old Installers search. Always check first.
public struct FoundItem: Sendable, Identifiable, Hashable {
    public internal(set) var path: String
    public let kind: FoundKind
    public let bytes: UInt64
    public let files: Int
    public let modified: Date?
    public let created: Date?
    public let identity: FileIdentity
    /// The app identifier a leftover is named after.
    public let identifier: String?
    /// The identifier a leftover is grouped under.
    public let group: String?
    /// What to call it, or its group.
    public let name: String
    /// Why it may be shared with something installed. Nil if nothing suggests it.
    public let shared: String?
    /// The installed app an installer's name matches.
    public let installedName: String?

    public var id: String { path }
}

public struct SweepProgress: Sendable, Equatable {
    public let done: Int
    /// Zero while it is not known.
    public let total: Int
    public let current: String?
}

public enum SweepEvent: Sendable {
    case progress(SweepProgress)
    case found(FoundItem)
    /// Something that was left out or could not be looked at.
    case note(String)
    /// The name of a folder that should have been looked in and could not be read.
    case unreadable(String)
    /// Leftover names that are not app identifiers, and so are not listed.
    case plainNames(Int)
}

/// One search and the removal of what it found.
public protocol Sweeper: Sendable {
    func find() -> AsyncStream<SweepEvent>
    /// Checks each item again immediately before moving it to the Trash.
    func remove(_ items: [FoundItem]) async -> UninstallReport
    func restore(_ report: UninstallReport) async -> [SkippedRemoval]
}

extension Sweeper {
    /// Runs `search` away from the caller. Ending the iteration stops it.
    func events(_ search: @escaping @Sendable (AsyncStream<SweepEvent>.Continuation) async -> Void)
        -> AsyncStream<SweepEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await search(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
