// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).
import Darwin

/// Files from this size on get a node of their own. Smaller ones only count towards their folder.
private let bigFile: UInt64 = 1_000_000
/// The contents are in the cloud. Listing such a folder would download it.
private let datalessFlag: UInt32 = 0x4000_0000
private let cacheTagHeader = Array("Signature: 8a477f597d28d172789f06886806bc55".utf8)

/// One entry as `getattrlistbulk(2)` returns it.
private struct Entry {
    var name: Range<Int> = 0..<0
    var failed = false
    var isRegular = false
    var isFolder = false
    var isMounted = false
    var flags: UInt32 = 0
    var device: Int32 = 0
    var inode: UInt64 = 0
    var links: UInt32 = 1
    var cloneID: UInt64 = 0
    var clones: UInt32 = 0
    var bytes: UInt64 = 0
    var modified: UInt32 = 0
    var changedAt = Stamp(seconds: 0, nanoseconds: 0)
    /// When anything about the item last changed, its name and place included.
    var statusChanged: Int64 = 0
}

/// Reads fields one after another and remembers if any would leave the entry.
private struct Cursor {
    let buffer: UnsafeRawBufferPointer
    var at: Int
    let end: Int
    var overran = false

    mutating func read<T: BitwiseCopyable>(_ type: T.Type, empty: T) -> T {
        guard at + MemoryLayout<T>.size <= end else {
            overran = true
            return empty
        }
        defer { at += MemoryLayout<T>.size }
        return buffer.loadUnaligned(fromByteOffset: at, as: T.self)
    }

    mutating func u32() -> UInt32 { read(UInt32.self, empty: 0) }
    mutating func u64() -> UInt64 { read(UInt64.self, empty: 0) }
}

/// Decodes the entry in `buffer[start..<end]`: its length, five words that say which attributes
/// follow, then those attributes in the order of their bits.
private func decode(_ buffer: UnsafeRawBufferPointer, start: Int, end: Int) -> Entry {
    var cursor = Cursor(buffer: buffer, at: start + 4, end: end)
    let common = cursor.u32()
    _ = cursor.u32()
    let folder = cursor.u32()
    let file = cursor.u32()
    let extended = cursor.u32()
    var entry = Entry()
    if common & 0x2000_0000 != 0 { entry.failed = cursor.u32() != 0 }
    if common & 0x1 != 0 {
        let reference = cursor.at
        let offset = Int(Int32(bitPattern: cursor.u32()))
        // The length counts the NUL at the end.
        let length = max(Int(cursor.u32()) - 1, 0)
        let from = reference + offset
        if from >= start && from + length <= end { entry.name = from..<from + length }
    }
    if common & 0x2 != 0 { entry.device = Int32(bitPattern: cursor.u32()) }
    if common & 0x8 != 0 {
        let type = cursor.u32()
        entry.isRegular = type == 1
        entry.isFolder = type == 2
    } else {
        entry.failed = true
    }
    if common & 0x400 != 0 {
        let seconds = Int64(bitPattern: cursor.u64())
        entry.modified = UInt32(clamping: seconds)
        entry.changedAt = Stamp(seconds: Int(seconds), nanoseconds: Int(Int64(bitPattern: cursor.u64())))
    }
    if common & 0x800 != 0 {
        let seconds = Int(Int64(bitPattern: cursor.u64()))
        entry.statusChanged = nanoseconds(seconds, Int(Int64(bitPattern: cursor.u64())))
    }
    if common & 0x4_0000 != 0 { entry.flags = cursor.u32() }
    if common & 0x200_0000 != 0 { entry.inode = cursor.u64() }
    if folder & 0x4 != 0 { entry.isMounted = cursor.u32() != 0 }
    if file & 0x1 != 0 { entry.links = cursor.u32() }
    if file & 0x4 != 0 { entry.bytes = UInt64(max(Int64(bitPattern: cursor.u64()), 0)) }
    if extended & 0x100 != 0 { entry.cloneID = cursor.u64() }
    if extended & 0x1000 != 0 { entry.clones = cursor.u32() }
    if cursor.overran || entry.name.isEmpty { entry.failed = true }
    return entry
}

/// Finds modifications made since a scan. Times ahead of the clock count only if the scan
/// had not already seen one as late.
struct ChangeWindow {
    let since: Stamp
    let newest: UInt32
    let now = Stamp.now()

    func contains(_ modified: Stamp) -> Bool {
        modified > since && (modified <= now || modified.seconds > Int(newest))
    }
}

/// Lists folders with sizes and times, hundreds of entries per call. One per worker.
final class BulkReader {
    private static let size = 256 * 1024
    private let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: size, alignment: 8)

    var window: ChangeWindow?

    deinit { buffer.deallocate() }

    /// Lists the folder at `path`. Links are never followed.
    func list(_ path: [UInt8], isCancelled: () -> Bool) -> Listing {
        var listing = Listing()
        let fd = (path + [0]).withUnsafeBytes { bytes in
            open(bytes.baseAddress!.assumingMemoryBound(to: CChar.self),
                 O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK)
        }
        guard fd >= 0 else {
            listing.denied = true
            return listing
        }
        defer { close(fd) }
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        // Returned attributes, error, name, device, type, modification and change time, flags and inode.
        want.commonattr = 0xA204_0C0B
        want.dirattr = 0x4   // Mount status.
        want.fileattr = 0x5  // Link count and allocated size.
        want.forkattr = 0x1100  // Clone ID and number of clones.
        while !isCancelled() {
            // Do not follow links, and allow the extended attributes.
            let count = getattrlistbulk(fd, &want, buffer.baseAddress!, Self.size, 0x21)
            if count < 0 && errno == EINTR { continue }
            if count < 0 { listing.denied = true }
            if count <= 0 { break }
            read(Int(count), in: fd, into: &listing)
        }
        return listing
    }

    private func read(_ count: Int, in fd: Int32, into listing: inout Listing) {
        let raw = UnsafeRawBufferPointer(buffer)
        var at = 0
        for _ in 0..<count {
            guard at + 4 <= raw.count else { return listing.denied = true }
            let length = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            guard length >= 24, at + length <= raw.count else { return listing.denied = true }
            let entry = decode(raw, start: at, end: at + length)
            at += length
            if entry.failed {
                listing.denied = true
            } else {
                add(entry, name: UnsafeRawBufferPointer(rebasing: raw[entry.name]), in: fd, to: &listing)
            }
        }
    }

    private func add(_ entry: Entry, name: UnsafeRawBufferPointer, in fd: Int32, to listing: inout Listing) {
        let dataless = entry.flags & datalessFlag != 0
        let mark = Marks.of(name, isRegular: entry.isRegular)
        if mark != .cacheTag || (entry.isRegular && !dataless && hasCacheTag(in: fd, inode: entry.inode)) {
            listing.marks.formUnion(mark)
        }
        if entry.isMounted { listing.mounted = true }
        if window?.contains(entry.changedAt) == true { listing.changed = true }
        if entry.isMounted || dataless {
            listing.skipped = true
            if entry.isFolder { return }
        }
        if entry.isFolder {
            listing.addKid(name: name, isFolder: true)
            listing.kids[listing.kids.count - 1].device = entry.device
            listing.kids[listing.kids.count - 1].inode = entry.inode
            listing.kids[listing.kids.count - 1].modified = entry.modified
            listing.kids[listing.kids.count - 1].changedAt = entry.statusChanged
            return
        }
        listing.files += 1
        listing.allocated += entry.bytes
        listing.modified = max(listing.modified, entry.modified)
        // On APFS a file's first clone ID is its inode, so the two never name different files.
        let shared = (entry.links > 1 || entry.clones > 1) && entry.bytes > 0
            ? SharedSpace(device: entry.device, id: entry.clones > 1 ? entry.cloneID : entry.inode)
            : nil
        // Every hard link is a name, and every clone beyond the first adds one.
        let names = max(entry.links, 1) &+ max(entry.clones, 1) &- 1
        if entry.bytes >= bigFile {
            listing.addKid(name: name, isFolder: false)
            let last = listing.kids.count - 1
            listing.kids[last].bytes = entry.bytes
            listing.kids[last].device = entry.device
            listing.kids[last].inode = entry.inode
            listing.kids[last].modified = entry.modified
            listing.kids[last].shared = shared
            listing.kids[last].links = entry.links
            listing.kids[last].names = names
        } else if let shared {
            listing.smallShared.append(SharedEntry(space: shared, bytes: entry.bytes, names: names))
        } else {
            listing.loose += entry.bytes
        }
    }

    /// Only the fixed header counts, see https://bford.info/cachedir/. The name can change after
    /// the listing, so the opened file is checked again.
    private func hasCacheTag(in fd: Int32, inode: UInt64) -> Bool {
        let file = openat(fd, "CACHEDIR.TAG", O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return false }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_ino == inode, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & datalessFlag == 0 else { return false }
        var header = [UInt8](repeating: 0, count: cacheTagHeader.count)
        let got = header.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, $0.count) }
        return got == header.count && header == cacheTagHeader
    }
}
