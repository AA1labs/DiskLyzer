import Foundation

/// Index of a node in a snapshot. The root is 0.
public typealias NodeID = UInt32

public enum NodeKind: Sendable { case folder, file }

public struct FileIdentity: Hashable, Sendable {
    public let device: Int32
    public let inode: UInt64
    public init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

public enum Verdict: String, Sendable, CaseIterable { case safe, checkFirst, keep }

public struct Assessment: Hashable, Sendable {
    public let verdict: Verdict
    /// Nil for protected paths.
    public let category: Category?
    public let reason: String
    public let remedy: String?
    public init(verdict: Verdict, category: Category?, reason: String, remedy: String?) {
        self.verdict = verdict
        self.category = category
        self.reason = reason
        self.remedy = remedy
    }
}

public struct NodeInfo: Identifiable, Sendable {
    public let id: NodeID
    public let parent: NodeID?
    public let name: String
    public let kind: NodeKind
    public let bytes: UInt64
    /// Whole subtree.
    public let fileCount: Int
    /// Whole subtree.
    public let folderCount: Int
    public let modified: Date?
    public let isIncomplete: Bool
    public let assessment: Assessment?
}

public struct ScanUpdate: Sendable {
    public let snapshot: DiskSnapshot
    public let isComplete: Bool
    /// The folder that has been listing longest when none has finished for 5 seconds.
    public let waitingOn: String?
    /// A folder being read as the update was made. Nil between two folders and when complete.
    public let currentFolder: String?
    /// The folders directly in the root with nothing left to read, so that their figures are final.
    public var finishedFolders: Set<NodeID> = []
}

public enum ScanError: Error, LocalizedError {
    case notAFolder(String), unreadableRoot(String)

    public var errorDescription: String? {
        switch self {
        case .notAFolder(let path): "Not a folder: \(path)"
        case .unreadableRoot(let path):
            "The folder cannot be read: \(path). Check its permissions and Full Disk Access."
        }
    }
}
