import Foundation

/// A finished scan as it is kept between launches.
public struct RememberedScan: Sendable {
    /// Raise this whenever the meaning of the node flags, marks, categories or rules changes, so
    /// that a scan judged by the old rules is not offered again. A test pins the raw values.
    static let formatVersion: UInt32 = 2
    static let magic = Array("DLZSCAN\0".utf8)

    /// Without what was removed. Read back from data, it is marked as remembered.
    public let snapshot: DiskSnapshot
    public let finished: Date
    /// The scanned volume's figures at the time, or nil when a folder was scanned.
    public let volume: VolumeInfo?

    public init(snapshot: DiskSnapshot, finished: Date, volume: VolumeInfo?) {
        self.snapshot = snapshot
        self.finished = finished
        self.volume = volume
    }

    /// Whether the scanned folder is still there and still the same one.
    public var rootIsUnchanged: Bool {
        var info = stat()
        guard let root = snapshot.identity(of: 0), lstat(snapshot.rootPath, &info) == 0,
              info.st_mode & S_IFMT == S_IFDIR else { return false }
        return FileIdentity(device: info.st_dev, inode: info.st_ino) == root
    }
}

extension VolumeInfo {
    /// The same figures after `bytes` of the scanned files were deleted for good.
    public func freeing(_ bytes: UInt64) -> VolumeInfo {
        VolumeInfo(url: url, name: name, total: total, free: min(total, free + min(bytes, total)),
                   freeWithPurgeable: min(total, freeWithPurgeable + min(bytes, total)), traits: traits)
    }
}

public enum ArchiveError: Error, Equatable {
    case notAScan, wrongVersion, damaged
}
