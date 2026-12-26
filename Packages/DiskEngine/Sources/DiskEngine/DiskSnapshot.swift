import Foundation

struct NodeFlags: OptionSet, Sendable {
    var rawValue: UInt16

    static let folder = NodeFlags(rawValue: 1)
    static let incomplete = NodeFlags(rawValue: 2)
    /// Projects can live here.
    static let project = NodeFlags(rawValue: 4)
    /// Below a flagged folder.
    static let inside = NodeFlags(rawValue: 8)
    static let flagged = NodeFlags(rawValue: 16)
    static let protectedSubtree = NodeFlags(rawValue: 32)
    static let protectedExact = NodeFlags(rawValue: 64)
    static let checkout = NodeFlags(rawValue: 128)
    /// The node or something below it must be kept.
    static let containsKeep = NodeFlags(rawValue: 256)
    static let removed = NodeFlags(rawValue: 512)
    static let deviceSupport = NodeFlags(rawValue: 1024)

    static let keep: NodeFlags = [.protectedSubtree, .protectedExact, .checkout]
}

/// One folder or large file. Kept small because a disk has millions of them.
struct Node: Sendable {
    var bytes: UInt64 = 0
    var inode: UInt64 = 0
    /// Like `bytes`, but counting hard links and clones every time they appear.
    var allocated: UInt64 = 0
    var device: Int32 = 0
    /// 0 for the root, which also has no siblings, so 0 ends a child list too.
    var parent: UInt32 = 0
    var firstChild: UInt32 = 0
    var nextSibling: UInt32 = 0
    var nameAt: UInt32 = 0
    var files: UInt32 = 0
    var folders: UInt32 = 0
    /// Unix seconds of the newest change in the subtree.
    var modified: UInt32 = 0
    var nameLength: UInt16 = 0
    var marks = Marks(rawValue: 0)
    var flags = NodeFlags(rawValue: 0)
    var category: Category?
}

/// An immutable picture of the tree.
public struct DiskSnapshot: Sendable {
    public let rootPath: String
    public var unreadableCount: Int { unreadable }

    var nodes: [Node]
    /// The raw bytes of every name.
    let names: [UInt8]
    /// Folders that a rule matched.
    let candidates: [UInt32]
    let unreadable: Int
    /// When the scan began.
    let started: Stamp
    /// Read back from a saved scan, so nothing in it may be removed until it is confirmed unchanged.
    public internal(set) var isRemembered = false
    /// What a rescan builds on. Nil for a picture of a running scan.
    var recipe: ScanRecipe?
    /// Made by a rescan that took unchanged folders from memory.
    public internal(set) var isFastRescan = false
    /// Bytes that a rescan may have counted twice.
    public var uncertainBytes: UInt64 { recipe?.uncertain ?? 0 }
    /// The last file system event before the scan, to watch from.
    public var eventID: UInt64? { recipe.map(\.origin.eventID) }

    init(rootPath: String, nodes: [Node], names: [UInt8], candidates: [UInt32], unreadable: Int,
         started: Stamp, recipe: ScanRecipe? = nil) {
        self.recipe = recipe
        self.rootPath = rootPath
        self.nodes = nodes
        self.names = names
        self.candidates = candidates
        self.unreadable = unreadable
        self.started = started
    }

    private func node(_ id: NodeID) -> Node? {
        guard Int(id) < nodes.count, !nodes[Int(id)].flags.contains(.removed) else { return nil }
        return nodes[Int(id)]
    }

    private func nameBytes(_ node: Node) -> ArraySlice<UInt8> {
        names[Int(node.nameAt)..<Int(node.nameAt) + Int(node.nameLength)]
    }

    public func info(_ id: NodeID) -> NodeInfo? {
        guard let node = node(id) else { return nil }
        let name = id == 0
            ? (rootPath as NSString).lastPathComponent
            : String(decoding: nameBytes(node), as: UTF8.self)
        return NodeInfo(
            id: id, parent: id == 0 ? nil : node.parent, name: name,
            kind: node.flags.contains(.folder) ? .folder : .file, bytes: node.bytes,
            fileCount: Int(node.files), folderCount: Int(node.folders),
            modified: node.modified == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(node.modified)),
            isIncomplete: node.flags.contains(.incomplete), assessment: assessment(node))
    }

    private func assessment(_ node: Node) -> Assessment? {
        if !node.flags.isDisjoint(with: .keep) {
            let reason = node.flags.contains(.checkout)
                ? "A Git repository, which may hold work that exists nowhere else."
                : "macOS or your own data depends on this location."
            return Assessment(verdict: .keep, category: nil, reason: reason, remedy: nil)
        }
        guard let category = node.category, node.flags.isDisjoint(with: [.incomplete, .containsKeep])
        else { return nil }
        if node.flags.contains(.deviceSupport) {
            return Assessment(
                verdict: .checkFirst, category: category,
                reason: "Debug symbols copied from devices you connected.",
                remedy: "Comes back when the same device and system version are connected again")
        }
        return Assessment(
            verdict: category.verdict, category: category, reason: category.reason, remedy: category.remedy)
    }

    private func childIDs(of id: NodeID) -> [NodeID] {
        var out: [NodeID] = []
        var next = node(id)?.firstChild ?? 0
        while next != 0 {
            out.append(next)
            next = nodes[Int(next)].nextSibling
        }
        return out
    }

    /// Largest first.
    public func children(of id: NodeID) -> [NodeInfo] {
        childIDs(of: id)
            .sorted { (nodes[Int($0)].bytes, $1) > (nodes[Int($1)].bytes, $0) }
            .compactMap(info)
    }

    /// The direct child whose name has exactly these bytes. It reads the tree, never the disk.
    public func child(of id: NodeID, named name: String) -> NodeID? {
        childIDs(of: id).first { nameBytes(nodes[Int($0)]).elementsEqual(name.utf8) }
    }

    /// Bytes of the direct files that have no node of their own.
    public func looseBytes(of id: NodeID) -> UInt64 {
        guard let node = node(id), node.flags.contains(.folder) else { return 0 }
        let inChildren = childIDs(of: id).reduce(UInt64(0)) { $0 + nodes[Int($1)].bytes }
        return node.bytes > inChildren ? node.bytes - inChildren : 0
    }

    /// Nil if a name is not valid UTF-8, so the path cannot be written exactly.
    public func path(of id: NodeID) -> String? {
        guard node(id) != nil else { return nil }
        var parts: [String] = []
        for step in ancestors(of: id).dropFirst() {
            guard let part = String(bytes: nameBytes(nodes[Int(step)]), encoding: .utf8) else { return nil }
            parts.append(part)
        }
        if parts.isEmpty { return rootPath }
        return (rootPath == "/" ? "" : rootPath) + "/" + parts.joined(separator: "/")
    }

    /// Root first, includes `id`.
    public func ancestors(of id: NodeID) -> [NodeID] {
        guard node(id) != nil else { return [] }
        var out = [id]
        var at = id
        while at != 0 {
            at = nodes[Int(at)].parent
            out.append(at)
        }
        return out.reversed()
    }

    public func identity(of id: NodeID) -> FileIdentity? {
        node(id).map { FileIdentity(device: $0.device, inode: $0.inode) }
    }

    /// What the scan saw in an item, to compare against before deleting it.
    func contents(of id: NodeID) -> ScannedContents? {
        node(id).map {
            ScannedContents(isFolder: $0.flags.contains(.folder), files: Int($0.files), folders: Int($0.folders),
                            allocated: $0.allocated, newest: $0.modified, started: started)
        }
    }

    /// Flagged folders in and including `scope` that are safe or need a check, largest first.
    public func problems(in scope: NodeID) -> [NodeInfo] {
        candidates
            .filter { id in
                guard let node = node(id), node.bytes > 0 else { return false }
                var at = id
                while at != scope && at != 0 { at = nodes[Int(at)].parent }
                return at == scope
            }
            .sorted { (nodes[Int($0)].bytes, $1) > (nodes[Int($1)].bytes, $0) }
            .compactMap(info)
            .filter { $0.assessment.map { $0.verdict != .keep } ?? false }
    }

    /// Whether the node or anything below it has the verdict `.keep`.
    public func containsProtected(_ id: NodeID) -> Bool {
        node(id)?.flags.contains(.containsKeep) ?? false
    }

    /// A copy without `id` and everything below it. The root cannot be removed.
    public func removing(_ id: NodeID) -> DiskSnapshot { removing([id]) }

    /// A copy without any of `ids`, copied once however many there are.
    public func removing(_ ids: [NodeID]) -> DiskSnapshot {
        var copy = self
        for id in ids where id != 0 && copy.node(id) != nil { copy.discard(id) }
        return copy
    }

    private mutating func discard(_ id: NodeID) {
        let gone = nodes[Int(id)]
        unlink(id)
        // The folder's listing is no longer what was read.
        recipe?.nodes[Int(gone.parent)].state.insert(.stale)
        var doomed = [id]
        while let next = doomed.popLast() {
            doomed.append(contentsOf: childIDs(of: next))
            nodes[Int(next)].flags.insert(.removed)
        }
        let isFolder = gone.flags.contains(.folder)
        let files = isFolder ? gone.files : 1
        let folders: UInt32 = isFolder ? gone.folders + 1 : 0
        var at = gone.parent
        while true {
            nodes[Int(at)].bytes -= min(gone.bytes, nodes[Int(at)].bytes)
            nodes[Int(at)].allocated -= min(gone.allocated, nodes[Int(at)].allocated)
            nodes[Int(at)].files -= min(files, nodes[Int(at)].files)
            nodes[Int(at)].folders -= min(folders, nodes[Int(at)].folders)
            refreshContainsKeep(at)
            if at == 0 { break }
            at = nodes[Int(at)].parent
        }
    }

    private mutating func unlink(_ id: NodeID) {
        let node = nodes[Int(id)]
        let parent = Int(node.parent)
        if nodes[parent].firstChild == id {
            nodes[parent].firstChild = node.nextSibling
            return
        }
        var at = Int(nodes[parent].firstChild)
        while nodes[at].nextSibling != id { at = Int(nodes[at].nextSibling) }
        nodes[at].nextSibling = node.nextSibling
    }

    private mutating func refreshContainsKeep(_ id: NodeID) {
        let own = !nodes[Int(id)].flags.isDisjoint(with: .keep)
        if own || childIDs(of: id).contains(where: { nodes[Int($0)].flags.contains(.containsKeep) }) {
            nodes[Int(id)].flags.insert(.containsKeep)
        } else {
            nodes[Int(id)].flags.remove(.containsKeep)
        }
    }
}
