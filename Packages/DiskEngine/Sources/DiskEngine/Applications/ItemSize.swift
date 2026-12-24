import Foundation

/// Allocated size of a file or folder, counted the way the scan counts it: links are not
/// followed and space shared by several names counts once.
final class ItemSizer {
    private let reader = BulkReader()

    struct Size {
        var bytes: UInt64 = 0
        /// Folders inside it that could not be read.
        var denied = false
    }

    func size(of path: String) throws -> Size {
        var info = stat()
        guard lstat(path, &info) == 0 else { return Size(denied: true) }
        guard info.st_mode & S_IFMT == S_IFDIR else { return Size(bytes: UInt64(info.st_blocks) * 512) }
        var total = Size()
        var counted: Set<SharedSpace> = []
        var queue = [Array(path.utf8)]
        while let folder = queue.popLast() {
            try Task.checkCancellation()
            let listing = reader.list(folder) { Task.isCancelled }
            total.denied = total.denied || listing.denied
            total.bytes += listing.loose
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
        return total
    }
}
