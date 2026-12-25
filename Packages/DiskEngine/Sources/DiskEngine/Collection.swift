import Foundation

/// What the scan saw in a collected item.
public struct ScannedContents: Hashable, Sendable {
    let isFolder: Bool
    let files, folders: Int
    let allocated: UInt64
    let newest: UInt32
    let started: Stamp
}

public struct CollectedItem: Identifiable, Hashable, Sendable {
    public let id: NodeID
    public let path: String
    public let bytes: UInt64
    public let identity: FileIdentity
    public let assessment: Assessment?
    /// Without this, the item cannot be deleted permanently.
    public let contents: ScannedContents?
    /// From a remembered scan, so even a move to the Trash needs the contents confirmed.
    public let isRemembered: Bool
    public init(id: NodeID, path: String, bytes: UInt64, identity: FileIdentity, assessment: Assessment?,
                contents: ScannedContents? = nil, isRemembered: Bool = false) {
        self.id = id
        self.path = path
        self.bytes = bytes
        self.identity = identity
        self.assessment = assessment
        self.contents = contents
        self.isRemembered = isRemembered
    }
}

public enum CollectRefusal: Error, LocalizedError, Equatable {
    case scanRoot, protected, incomplete, trashFolder, unrepresentablePath, scanInProgress

    public var errorDescription: String? {
        switch self {
        case .scanRoot: "The scanned folder itself cannot be removed by the app."
        case .protected: "This is protected, or contains something that is."
        case .incomplete: "Parts of this folder could not be read, so it cannot be removed by the app."
        case .trashFolder: "This is in the Trash. Empty the Trash to free the space."
        case .unrepresentablePath: "The path of this item cannot be written exactly."
        case .scanInProgress: "Wait for the scan to finish."
        }
    }
}

/// The items chosen for removal. No item lies inside another.
public struct Collection: Sendable {
    public let items: [CollectedItem]
    public var totalBytes: UInt64 { items.reduce(0) { $0 + $1.bytes } }

    public init() { items = [] }
    private init(_ items: [CollectedItem]) { self.items = items }

    public func adding(_ id: NodeID, from snapshot: DiskSnapshot,
                       scanComplete: Bool) -> Result<Collection, CollectRefusal> {
        guard scanComplete else { return .failure(.scanInProgress) }
        if id == 0 { return .failure(.scanRoot) }
        guard let info = snapshot.info(id), let identity = snapshot.identity(of: id) else {
            return .failure(.unrepresentablePath)
        }
        if snapshot.containsProtected(id) { return .failure(.protected) }
        guard let path = snapshot.path(of: id) else { return .failure(.unrepresentablePath) }
        if pathComponents(path).contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) {
            return .failure(.trashFolder)
        }
        if info.isIncomplete { return .failure(.incomplete) }
        if items.contains(where: { isPath(path, within: $0.path) }) { return .success(self) }
        let item = CollectedItem(
            id: id, path: path, bytes: info.bytes, identity: identity, assessment: info.assessment,
            contents: snapshot.contents(of: id), isRemembered: snapshot.isRemembered)
        return .success(Collection(items.filter { !isPath($0.path, within: path) } + [item]))
    }

    public func removing(_ id: NodeID) -> Collection { Collection(items.filter { $0.id != id }) }
}
