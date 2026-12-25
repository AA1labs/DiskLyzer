import Foundation

public struct DuplicateFile: Identifiable, Sendable {
    public let id: NodeID
    public let path: String
    public let allocated: UInt64
    public let modified: Date
    /// A clone or a hard link, so removing it may free little or nothing.
    public let sharesStorage: Bool
    let probe: FileProbe
}

/// Files with identical contents. Which to remove is left to the user.
public struct DuplicateGroup: Identifiable, Sendable {
    /// The logical size of each file.
    public let size: UInt64
    public let files: [DuplicateFile]
    let digest: Data
    public var id: Data { digest }

    /// What removing all copies but one can free. Never more than that.
    public var reclaimableBytes: UInt64 {
        var freeable: [UInt64: UInt64] = [:]
        var keptElsewhere = false
        for file in files {
            let probe = file.probe
            let family = probe.clones > 1 ? files.filter { $0.probe.cloneID == probe.cloneID }.count : 1
            // Space held by a name or clone outside the group stays in use.
            if probe.links > 1 || probe.clones > family {
                keptElsewhere = true
                continue
            }
            let unit = probe.clones > 1 ? probe.cloneID : probe.identity.inode
            freeable[unit] = max(freeable[unit] ?? 0, probe.allocated)
        }
        let total = freeable.values.reduce(0, +)
        return keptElsewhere ? total : total - (freeable.values.max() ?? 0)
    }

    /// Show the reclaimable size as "up to".
    public var isUpperBound: Bool { files.contains(where: \.sharesStorage) }
}

public struct DuplicateSkips: Sendable, Equatable {
    /// Changed or gone since the scan.
    public var changed = 0
    public var unreadable = 0
    public var cloudOnly = 0
    /// In packages, protected places, projects and caches.
    public var excluded = 0
}

public struct DuplicateProgress: Sendable {
    public let filesDone, filesTotal: Int
    public let bytesRead: UInt64
    public let skipped: DuplicateSkips
}

public struct DuplicateReport: Sendable {
    /// Largest reclaimable first.
    public let groups: [DuplicateGroup]
    public let skipped: DuplicateSkips
}

public enum DuplicateEvent: Sendable {
    case progress(DuplicateProgress)
    case group(DuplicateGroup)
    /// Not sent if the search was cancelled.
    case finished(DuplicateReport)
}
