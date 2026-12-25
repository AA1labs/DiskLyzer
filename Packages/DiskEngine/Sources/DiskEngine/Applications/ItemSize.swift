import Foundation

/// Allocated size of a file or folder, counted the way the scan counts it: links are not
/// followed and space shared by several names counts once.
final class ItemSizer {
    private let reader = BulkReader()

    struct Size {
        var bytes: UInt64 = 0
        /// Folders inside it that could not be read.
        var denied = false
        var files = 0
        /// The latest change inside it, or of the item itself.
        var modified: Date?
    }

    func size(of path: String) throws -> Size {
        var info = stat()
        guard lstat(path, &info) == 0 else { return Size(denied: true) }
        var newest = UInt32(clamping: info.st_mtimespec.tv_sec)
        guard info.st_mode & S_IFMT == S_IFDIR else {
            return Size(bytes: UInt64(info.st_blocks) * 512, files: 1, modified: date(newest))
        }
        var total = Size()
        var counted: Set<SharedSpace> = []
        var queue = [Array(path.utf8)]
        while let folder = queue.popLast() {
            try Task.checkCancellation()
            let listing = reader.list(folder) { Task.isCancelled }
            total.denied = total.denied || listing.denied
            total.bytes += listing.loose
            total.files += Int(listing.files)
            newest = listing.kids.reduce(max(newest, listing.modified)) { max($0, $1.modified) }
            for file in listing.smallShared where counted.insert(file.space).inserted { total.bytes += file.bytes }
            for kid in listing.kids {
                if kid.isFolder {
                    let name = listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]
                    queue.append(folder + [UInt8(ascii: "/")] + name)
                } else if kid.shared.map({ counted.insert($0).inserted }) ?? true {
                    total.bytes += kid.bytes
                }
            }
        }
        total.modified = date(newest)
        return total
    }

    private func date(_ seconds: UInt32) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }
}
