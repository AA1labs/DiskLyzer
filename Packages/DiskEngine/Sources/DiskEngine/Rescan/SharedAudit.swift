import Foundation

/// Checks after a pass that shared space is counted as a full scan would count it.
struct SharedAudit {
    private struct Known {
        var holders: Set<NodeID> = []
        var bytes: Set<UInt64> = []
        var names: UInt32 = 0
    }

    private let old: DiskSnapshot
    private var known: [SharedSpace: Known] = [:]
    private var files: [FileIdentity: [NodeID]]?

    init(_ old: DiskSnapshot) {
        self.old = old
        guard let recipe = old.recipe else { return }
        for (file, entry) in recipe.big where !old.nodes[Int(file)].flags.contains(.removed) {
            note(entry, in: old.nodes[Int(file)].parent)
        }
        for (folder, entries) in recipe.small where !old.nodes[Int(folder)].flags.contains(.removed) {
            for entry in entries { note(entry, in: folder) }
        }
    }

    private mutating func note(_ entry: SharedEntry, in folder: NodeID) {
        known[entry.space, default: Known()].holders.insert(folder)
        known[entry.space, default: Known()].bytes.insert(entry.bytes)
        known[entry.space, default: Known()].names = max(known[entry.space]?.names ?? 0, entry.names)
    }

    /// The old folders that must also be read, and the bytes that may now be counted twice.
    /// `fresh` pairs each folder that was read with its old id.
    mutating func check(_ new: DiskSnapshot, fresh: [(new: NodeID, old: NodeID?)])
        -> (more: Set<NodeID>, uncertain: UInt64) {
        var seen: [SharedSpace: UInt32] = [:]
        for entry in new.recipe?.big.values.map({ $0 }) ?? [] { seen[entry.space, default: 0] += 1 }
        for entry in (new.recipe?.small.values ?? [:].values).joined() { seen[entry.space, default: 0] += 1 }
        var more: Set<NodeID> = []
        var doubted: [SharedSpace: UInt64] = [:]
        for folder in fresh {
            let entries = new.sharedEntries(in: folder.new)
            if let before = folder.old {
                // What went or changed its size may be counted elsewhere with the old figure.
                for (gone, _) in old.sharedEntries(in: before)
                where !entries.contains(where: { $0.entry.space == gone.space && $0.entry.bytes == gone.bytes }) {
                    more.formUnion(known[gone.space]?.holders ?? [])
                }
            }
            for (entry, isBig) in entries {
                let before = known[entry.space]
                if let before, !before.bytes.contains(entry.bytes) { more.formUnion(before.holders) }
                guard seen[entry.space, default: 0] < entry.names else { continue }
                if isBig { more.formUnion(partners(of: entry.space)) }
                if before.map({ entry.names > $0.names }) ?? true { doubted[entry.space] = entry.bytes }
            }
        }
        return (more, doubted.values.reduce(0, +))
    }

    /// The folders of the old files that have this inode: the other name of a hard link, or the
    /// original of a clone, whose clone id is its inode. One already counted as shared needs no look.
    private mutating func partners(of space: SharedSpace) -> [NodeID] {
        if files == nil {
            var index: [FileIdentity: [NodeID]] = [:]
            for (id, node) in old.nodes.enumerated()
            where !node.flags.contains(.folder) && !node.flags.contains(.removed) {
                index[FileIdentity(device: node.device, inode: node.inode), default: []].append(NodeID(id))
            }
            files = index
        }
        return (files?[FileIdentity(device: space.device, inode: space.id)] ?? [])
            .filter { old.recipe?.big[$0]?.space != space }
            .map { old.nodes[Int($0)].parent }
    }
}
