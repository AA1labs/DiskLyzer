import Foundation

/// What Finder does for this app when a plain move is refused. Finder asks for the password itself.
public struct PrivilegedMover: Sendable {
    /// Moves all of them to the Trash in one go, so that the password is asked once.
    public var trash: @Sendable ([URL]) async throws -> Void
    /// Moves an item into a folder, under the name it has.
    public var move: @Sendable (URL, URL) async throws -> Void

    public init(trash: @escaping @Sendable ([URL]) async throws -> Void,
                move: @escaping @Sendable (URL, URL) async throws -> Void) {
        self.trash = trash
        self.move = move
    }

    public static let finder = PrivilegedMover(
        trash: { urls in try await FinderEvent.send { FinderEvent.delete(urls) } },
        move: { url, folder in try await FinderEvent.send { FinderEvent.move(url, into: folder) } })

    /// Empties all of the Trash, on every disk, for good.
    public static let emptyTrash: @Sendable () async throws -> Void = {
        try await FinderEvent.send { FinderEvent.empty() }
    }
}
