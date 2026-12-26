import Foundation

/// Decides for each folder of a rescan whether it is read or taken from memory. It never changes
/// during a pass, so the workers share it without a lock.
struct RescanPlan: Sendable {
    let old: DiskSnapshot
    private let recipe: ScanRecipe
    /// Folders that must be read.
    private(set) var changed: Set<NodeID> = [0]
    /// Folders below which everything is read.
    private var subtrees: Set<NodeID> = []
    /// Folders below which an event named something that is not in the tree.
    private var missing: Set<NodeID> = []
    /// Folders read because of files they share with a changed one.
    var forced: Set<NodeID> = []

    /// Nil if so much changed that reading everything is the better way.
    init?(old: DiskSnapshot, changes: ScanChanges, limit: Double) {
        guard let recipe = old.recipe else { return nil }
        self.old = old
        self.recipe = recipe
        var resolver = PathResolver(old)
        for path in changes.folders {
            guard let found = resolver.resolve(path) else { continue }
            changed.insert(found.id)
            if !found.isExact { missing.insert(found.id) }
        }
        for path in changes.subtrees {
            guard let found = resolver.resolve(path) else { continue }
            if found.isExact && found.id == 0 { return nil }
            changed.insert(found.id)
            if found.isExact { subtrees.insert(found.id) } else { missing.insert(found.id) }
        }
        let folders = old.nodes.reduce(0) {
            $1.flags.contains(.folder) && !$1.flags.contains(.removed) ? $0 + 1 : $0
        }
        // The root is read every time, so it does not count.
        guard Double(changed.count - 1) <= Double(folders) * limit else { return nil }
    }

    /// The listing of the folder from memory and the old id of each subfolder. Nil if it must be read.
    func remembered(_ id: NodeID, at path: [UInt8]) -> (listing: Listing, olds: [NodeID?])? {
        guard !changed.contains(id), !forced.contains(id), !subtrees.contains(id),
              recipe.nodes[Int(id)].state.isEmpty, let found = old.listing(for: id) else { return nil }
        var listing = found.listing
        let ids = found.kids
        var olds: [NodeID?] = []
        olds.reserveCapacity(ids.count)
        for (index, child) in ids.enumerated() {
            let kid = listing.kids[index]
            let name = listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]
            guard kid.isFolder else {
                // A file that is held open sends no event, so the big ones are looked at.
                guard FileFacts(path: join(path, name))?.agrees(with: kid) == true else { return nil }
                olds.append(nil)
                continue
            }
            // Its own times are stale, as its parent was not listed again.
            if changed.contains(child) || subtrees.contains(child) {
                guard let now = FolderFacts(path: join(path, name)), now.device == kid.device,
                      now.inode == kid.inode else { return nil }
                listing.kids[index].modified = now.modified
                listing.kids[index].changedAt = now.changedAt
            }
            olds.append(subtrees.contains(child) ? nil : child)
        }
        return (listing, olds)
    }

    /// The old id of each subfolder of a folder that was just read, nil where all below it is read.
    func matches(for listing: Listing, of id: NodeID?, at path: [UInt8]) -> [NodeID?] {
        guard let id else { return Array(repeating: nil, count: listing.kids.count) }
        var known: [UInt64: NodeID] = [:]
        for child in old.listed(id) where old.nodes[Int(child)].flags.contains(.folder) {
            known[old.nodes[Int(child)].inode] = child
        }
        return listing.kids.map { kid in
            let name = listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]
            guard kid.isFolder, let child = known[kid.inode], old.nodes[Int(child)].device == kid.device,
                  old.nameSlice(child).elementsEqual(name), !subtrees.contains(child) else { return nil }
            // Moved and moved back, or changed in a way that no event names.
            if kid.changedAt != recipe.nodes[Int(child)].changedAt, missing.contains(id) || !changed.contains(child) {
                return nil
            }
            // Permissions are reported for the parent only.
            guard (join(path, name) + [0]).withUnsafeBytes({
                access($0.baseAddress!.assumingMemoryBound(to: CChar.self), R_OK | X_OK)
            }) == 0 else { return nil }
            return child
        }
    }

    private func join(_ folder: [UInt8], _ name: ArraySlice<UInt8>) -> [UInt8] {
        (folder.last == UInt8(ascii: "/") ? folder : folder + [UInt8(ascii: "/")]) + name
    }
}
