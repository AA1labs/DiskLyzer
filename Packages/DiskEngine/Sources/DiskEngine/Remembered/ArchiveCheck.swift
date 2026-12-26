/// What a scan's tree always satisfies, so that reading a loaded one can neither crash nor hang.
enum ArchiveCheck {
    /// Far above any disk, and low enough that sums of sizes cannot overflow.
    static let sizeLimit: UInt64 = 1 << 62
    /// Deeper than any path the scanner can open.
    private static let depthLimit: UInt16 = 4096

    static func rootPath(_ path: String) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              !pathComponents(path).contains(where: { $0 == "." || $0 == ".." })
        else { throw ArchiveError.damaged }
    }

    static func tree(_ nodes: [Node], names: [UInt8], candidates: [UInt32]) throws {
        guard let root = nodes.first, root.parent == 0, root.nextSibling == 0, root.nameLength == 0,
              root.flags.contains(.folder), root.bytes <= sizeLimit, root.allocated <= sizeLimit
        else { throw ArchiveError.damaged }
        try records(nodes, names: names)
        try links(nodes)
        var listed = [Bool](repeating: false, count: nodes.count)
        for candidate in candidates {
            let id = Int(candidate)
            guard id < nodes.count, !listed[id] else { throw ArchiveError.damaged }
            listed[id] = true
        }
    }

    /// What a rescan adds up from the recipe cannot overflow, and every id names the right thing.
    static func recipe(_ recipe: ScanRecipe, nodes: [Node]) throws {
        guard recipe.nodes.count == nodes.count, recipe.uncertain <= sizeLimit else { throw ArchiveError.damaged }
        var bytes: UInt64 = 0
        var files: UInt64 = 0
        func add(_ more: UInt64) throws {
            guard more <= sizeLimit - bytes else { throw ArchiveError.damaged }
            bytes += more
        }
        for node in recipe.nodes {
            try add(node.loose)
            try add(node.allocated)
            files += UInt64(node.files)
        }
        guard files <= UInt64(UInt32.max) else { throw ArchiveError.damaged }
        for (id, entry) in recipe.big {
            guard Int(id) < nodes.count, !nodes[Int(id)].flags.contains(.folder), entry.bytes <= sizeLimit
            else { throw ArchiveError.damaged }
        }
        for (id, entries) in recipe.small {
            guard Int(id) < nodes.count, nodes[Int(id)].flags.contains(.folder) else { throw ArchiveError.damaged }
            for entry in entries { try add(entry.bytes) }
        }
    }

    /// Every node on its own, and against its parent, which always comes first.
    private static func records(_ nodes: [Node], names: [UInt8]) throws {
        var depth = [UInt16](repeating: 0, count: nodes.count)
        for index in nodes.indices.dropFirst() {
            let node = nodes[index]
            let parent = Int(node.parent)
            guard parent < index, nodes[parent].flags.contains(.folder), depth[parent] < depthLimit,
                  !node.flags.contains(.removed), node.folders < UInt32.max,
                  isName(node, in: names), agrees(node.flags, with: nodes[parent].flags)
            else { throw ArchiveError.damaged }
            depth[index] = depth[parent] + 1
        }
        for node in nodes where !node.flags.isDisjoint(with: .keep) && !node.flags.contains(.containsKeep) {
            throw ArchiveError.damaged
        }
    }

    /// What must be kept or is incomplete shows on every folder above.
    private static func agrees(_ flags: NodeFlags, with parent: NodeFlags) -> Bool {
        (!flags.contains(.containsKeep) || parent.contains(.containsKeep))
            && (!flags.contains(.incomplete) || parent.contains(.incomplete))
    }

    private static func isName(_ node: Node, in names: [UInt8]) -> Bool {
        let start = Int(node.nameAt)
        let end = start + Int(node.nameLength)
        guard node.nameLength > 0, end <= names.count else { return false }
        let name = names[start..<end]
        return !name.contains(0) && !name.contains(UInt8(ascii: "/"))
            && !name.elementsEqual(".".utf8) && !name.elementsEqual("..".utf8)
    }

    /// Following the child lists from the root reaches each node once, from its own parent, and
    /// no folder is smaller than what is in it.
    private static func links(_ nodes: [Node]) throws {
        var seen = [Bool](repeating: false, count: nodes.count)
        var reached = 1
        for index in nodes.indices {
            var next = Int(nodes[index].firstChild)
            var bytes: UInt64 = 0
            var allocated: UInt64 = 0
            while next != 0 {
                guard next < nodes.count, !seen[next], Int(nodes[next].parent) == index,
                      nodes[next].bytes <= nodes[index].bytes - bytes,
                      nodes[next].allocated <= nodes[index].allocated - allocated
                else { throw ArchiveError.damaged }
                seen[next] = true
                reached += 1
                bytes += nodes[next].bytes
                allocated += nodes[next].allocated
                next = Int(nodes[next].nextSibling)
            }
        }
        guard reached == nodes.count else { throw ArchiveError.damaged }
    }
}
