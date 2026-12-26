import Foundation

/// Looks through an item immediately before it is removed, without following links. The top
/// folder can be the same one while its contents are not.
enum ContentsCheck {
    private struct Totals {
        var files = 0
        var folders = 0
        var allocated: UInt64 = 0
        var changed = false
        var newest: UInt32 = 0
    }

    /// Refuses an item that now holds a Git repository, a mounted volume or an unreadable folder.
    static func safety(of path: String, identity: FileIdentity) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw RemovalFailure(message: "Cannot check it.") }
        if info.st_mode & S_IFMT == S_IFDIR { _ = try walk(path, window: nil) }
    }

    /// The same checks, and the contents must be what the scan saw.
    static func unchanged(_ item: CollectedItem, at path: String) throws {
        let changed = RemovalFailure(message: "Changed since the scan. Rescan and review it again.")
        guard let scanned = item.contents else { throw changed }
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT == S_IFDIR) == scanned.isFolder else {
            throw changed
        }
        let window = ChangeWindow(since: scanned.started, newest: scanned.newest)
        let own = Stamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
        if window.contains(own) { throw changed }
        if !scanned.isFolder {
            guard allocatedSize(path) == scanned.allocated,
                  UInt32(clamping: own.seconds) <= scanned.newest else { throw changed }
            return
        }
        let now = try walk(path, window: window)
        // A rescan takes folders from memory, so what is newer than it recorded counts as changed.
        guard !now.changed, now.newest <= scanned.newest, now.files == scanned.files, now.folders == scanned.folders,
              now.allocated == scanned.allocated else { throw changed }
    }

    private static func walk(_ root: String, window: ChangeWindow?) throws -> Totals {
        let reader = BulkReader()
        reader.window = window
        var totals = Totals()
        var queue = [Array(root.utf8)]
        while let folder = queue.popLast() {
            let listing = reader.list(folder) { false }
            if listing.marks.contains(.git) || listing.marks.isSuperset(of: .bare) {
                throw RemovalFailure(message: "It now contains a Git repository.")
            }
            if listing.mounted { throw RemovalFailure(message: "A volume is now mounted inside it.") }
            if listing.denied { throw RemovalFailure(message: "A folder inside it cannot be read.") }
            totals.files += Int(listing.files)
            totals.allocated += listing.allocated
            totals.changed = totals.changed || listing.changed
            totals.newest = max(totals.newest, listing.modified)
            for kid in listing.kids where kid.isFolder {
                totals.folders += 1
                totals.newest = max(totals.newest, kid.modified)
                let name = listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]
                queue.append(folder + [UInt8(ascii: "/")] + name)
            }
        }
        return totals
    }

    /// The same attribute the scan reads.
    private static func allocatedSize(_ path: String) -> UInt64? {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)
        var reply = [UInt8](repeating: 0, count: 12)
        let status = reply.withUnsafeMutableBytes {
            getattrlist(path, &want, $0.baseAddress!, $0.count, UInt32(FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return nil }
        return reply.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self) }
    }
}
