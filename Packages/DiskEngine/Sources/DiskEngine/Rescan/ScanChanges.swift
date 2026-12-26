import Foundation

/// The folders that changed since a scan, as paths without a slash at the end.
public struct ScanChanges: Equatable, Sendable {
    /// Folders whose own entries changed.
    public var folders: Set<[UInt8]>
    /// Folders below which anything may have changed.
    public var subtrees: Set<[UInt8]>
    /// Every event up to this one is in here. What came later is for the next rescan.
    public var through: UInt64?

    public init(folders: [String] = [], subtrees: [String] = [], through: UInt64? = nil) {
        self.through = through
        self.folders = Set(folders.map { Self.trimmed(Array($0.utf8)) })
        self.subtrees = Set(subtrees.map { Self.trimmed(Array($0.utf8)) })
    }

    static func trimmed(_ path: [UInt8]) -> [UInt8] {
        var out = path[...]
        while out.count > 1 && out.last == UInt8(ascii: "/") { out = out.dropLast() }
        return Array(out)
    }
}
