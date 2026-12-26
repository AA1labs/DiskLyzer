// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).
import Foundation

/// A subfolder, or a file large enough for a node.
struct Kid: Sendable {
    var nameAt: Int
    var nameLength: Int
    var isFolder: Bool
    var bytes: UInt64 = 0
    var modified: UInt32 = 0
    var device: Int32 = 0
    var inode: UInt64 = 0
    /// Set for a file with several names or clones, whose space exists only once.
    var shared: SharedSpace?
    /// A file's hard link count, and how many names share its space.
    var links: UInt32 = 0
    var names: UInt32 = 0
    /// A folder's status change time.
    var changedAt: Int64 = 0
}

struct SharedSpace: Hashable, Sendable {
    let device: Int32
    let id: UInt64
}

/// What a worker found in one folder.
struct Listing: Sendable {
    var names: [UInt8] = []
    var kids: [Kid] = []
    /// Shared files too small for a node.
    var smallShared: [SharedEntry] = []
    /// Bytes of all files, shared or not.
    var allocated: UInt64 = 0
    /// Bytes of the other small files.
    var loose: UInt64 = 0
    var files: UInt32 = 0
    var modified: UInt32 = 0
    var marks = Marks(rawValue: 0)
    /// Something in the folder could not be read.
    var denied = false
    /// Something in the folder was left out on purpose: a mounted volume or cloud-only contents.
    var skipped = false
    var mounted = false
    /// Something was modified inside the watched window.
    var changed = false

    mutating func addKid(name: some Swift.Collection<UInt8>, isFolder: Bool) {
        kids.append(Kid(nameAt: names.count, nameLength: name.count, isFolder: isFolder))
        names.append(contentsOf: name)
    }
}

/// The single owner of the growing tree. A folder is always added after its parent, so parents
/// have lower IDs than their children.
struct TreeBuilder {
    private let rootPath: String
    private let rootParts: [String]
    private let started = Stamp.now()
    private let protected: ProtectedPaths
    private var nodes: [Node]
    private var names: [UInt8] = []
    private var candidates: [UInt32] = []
    private var counted: Set<SharedSpace> = []
    private var unreadable = 0
    /// Where a folder sits in the protected paths, for the few that lie on one.
    private var trie: [UInt32: Int] = [:]
    private var recipe = ScanRecipe()

    /// `rootPath` must be absolute and free of symlinks.
    init(rootPath: String, protected: ProtectedPaths, identity: FileIdentity = .init(device: 0, inode: 0),
         origin: ScanOrigin = ScanOrigin()) {
        recipe.origin = origin
        self.rootPath = rootPath
        self.protected = protected
        rootParts = pathComponents(rootPath)
        var root = Node()
        root.flags = .folder
        root.device = identity.device
        root.inode = identity.inode
        nodes = [root]
        protectRoot()
        if rootHoldsProjects() { nodes[0].flags.insert(.project) }
    }

    private func rootHoldsProjects() -> Bool {
        var path = ""
        var project = true
        for part in rootParts {
            path += "/" + part
            let own: Marks = exists(path + "/.git") ? .git : []
            project = holdsProjects(part, own: own, parent: project)
        }
        return project
    }

    /// Whether a folder above the root is a bare repository.
    private func isInBareRepository() -> Bool {
        var path = ""
        return rootParts.dropLast().contains { part in
            path += "/" + part
            return ["HEAD", "refs", "objects"].allSatisfy { exists(path + "/" + $0) }
        }
    }

    private func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private mutating func protectRoot() {
        var entry: Int? = 0
        var inSubtree = rootParts.contains { $0.lowercased() == ".git" } || isInBareRepository()
        for part in rootParts {
            if let at = entry, protected.entries[at].isSubtree { inSubtree = true }
            entry = entry.flatMap { protected.child(of: $0, named: part) }
        }
        if let at = entry {
            trie[0] = at
            if protected.entries[at].isSubtree { inSubtree = true }
            if protected.entries[at].isExact { keep(0, .protectedExact) }
        }
        if inSubtree { keep(0, .protectedSubtree) }
    }

    /// Adds the contents of the folder `id` and returns one new ID per kid.
    mutating func add(_ listing: Listing, to id: NodeID) -> [NodeID] {
        let i = Int(id)
        nodes[i].marks = listing.marks
        if listing.marks.isSuperset(of: .bare) { nodes[i].marks.insert(.git) }
        judge(id)
        record(listing, of: i)
        if listing.denied { unreadable += 1 }
        if listing.denied || listing.skipped { markIncomplete(id) }

        var ids: [NodeID] = []
        ids.reserveCapacity(listing.kids.count)
        var bytes = listing.loose
        var folders: UInt32 = 0
        var modified = listing.modified
        for kid in listing.kids {
            let child = addKid(kid, of: id, names: listing.names)
            ids.append(child)
            bytes += nodes[Int(child)].bytes
            modified = max(modified, kid.modified)
            if kid.isFolder { folders += 1 }
        }
        for small in listing.smallShared where counted.insert(small.space).inserted { bytes += small.bytes }
        grow(id, Growth(bytes: bytes, allocated: listing.allocated, files: listing.files, folders: folders,
                       modified: modified))
        return ids
    }

    /// Keeps what the node does not, so that the listing can be made again.
    private mutating func record(_ listing: Listing, of i: Int) {
        recipe.nodes[i].loose = listing.loose
        recipe.nodes[i].allocated = listing.allocated
        recipe.nodes[i].files = listing.files
        recipe.nodes[i].modified = listing.modified
        recipe.nodes[i].marks = listing.marks
        var state = ListingState()
        if listing.denied { state.insert(.denied) }
        if listing.skipped { state.insert(.skipped) }
        if listing.mounted { state.insert(.mounted) }
        recipe.nodes[i].state = state
        if !listing.smallShared.isEmpty { recipe.small[NodeID(i)] = listing.smallShared }
    }

    private mutating func addKid(_ kid: Kid, of parent: NodeID, names listed: [UInt8]) -> NodeID {
        let id = NodeID(nodes.count)
        let name = listed[kid.nameAt..<kid.nameAt + kid.nameLength]
        var node = Node()
        node.parent = parent
        node.nextSibling = nodes[Int(parent)].firstChild
        node.nameAt = UInt32(names.count)
        node.nameLength = UInt16(clamping: name.count)
        node.device = kid.device
        node.inode = kid.inode
        node.modified = kid.modified
        node.flags = kid.isFolder ? .folder : []
        if !kid.isFolder {
            node.allocated = kid.bytes
            node.bytes = kid.shared.map { counted.insert($0).inserted ? kid.bytes : 0 } ?? kid.bytes
        }
        let inherited = nodes[Int(parent)].flags
        if !inherited.isDisjoint(with: [.flagged, .inside]) { node.flags.insert(.inside) }
        names.append(contentsOf: name)
        nodes.append(node)
        var record = NodeRecipe()
        if kid.isFolder {
            record.ownModified = kid.modified
            record.changedAt = kid.changedAt
        } else {
            record.links = kid.links
            if let shared = kid.shared {
                recipe.big[id] = SharedEntry(space: shared, bytes: kid.bytes, names: kid.names)
            }
        }
        recipe.nodes.append(record)
        nodes[Int(parent)].firstChild = id
        if inherited.contains(.protectedSubtree) { keep(id, .protectedSubtree) }
        if let at = trie[parent], let below = protected.child(of: at, named: String(decoding: name, as: UTF8.self)) {
            trie[id] = below
            if protected.entries[below].isSubtree { keep(id, .protectedSubtree) }
            if protected.entries[below].isExact { keep(id, .protectedExact) }
        }
        return id
    }

    /// Decides what a folder is, now that the names in it are known.
    private mutating func judge(_ id: NodeID) {
        let i = Int(id)
        let marks = nodes[i].marks
        if marks.contains(.git) { keep(id, .checkout) }
        // A bare repository is all metadata, so nothing inside it may go.
        if marks.isSuperset(of: .bare) {
            keep(id, .protectedSubtree)
            nodes[i].flags.remove(.project)
            return
        }
        if id == 0 {
            if marks.contains(.git) { nodes[0].flags.insert(.project) }
            return
        }
        if nodes[i].flags.contains(.inside) { return }
        // A real checkout may itself be named target, .next or node_modules.
        if marks.contains(.git) {
            nodes[i].flags.insert(.project)
            return
        }
        let parent = nodes[i].parent
        let project = nodes[Int(parent)].flags.contains(.project)
        let own = name(id)
        let category = classify(
            name: own, parent: name(parent), grand: grandName(parent), own: marks,
            beside: nodes[Int(parent)].marks, project: project)
        if let category {
            nodes[i].category = category
            nodes[i].flags.insert(.flagged)
            if own == "iOS DeviceSupport" { nodes[i].flags.insert(.deviceSupport) }
            candidates.append(id)
        } else if holdsProjects(own, own: marks, parent: project) {
            nodes[i].flags.insert(.project)
        }
    }

    /// The root is called by its real path, so that the rules see what is above it.
    private func name(_ id: NodeID) -> String {
        if id == 0 { return rootParts.last ?? "" }
        let node = nodes[Int(id)]
        let start = Int(node.nameAt)
        return String(decoding: names[start..<start + Int(node.nameLength)], as: UTF8.self)
    }

    private func grandName(_ parent: NodeID) -> String {
        if parent == 0 { return rootParts.dropLast().last ?? "" }
        return name(nodes[Int(parent)].parent)
    }

    private mutating func keep(_ id: NodeID, _ flag: NodeFlags) {
        nodes[Int(id)].flags.insert(flag)
        var at = id
        while !nodes[Int(at)].flags.contains(.containsKeep) {
            nodes[Int(at)].flags.insert(.containsKeep)
            if at == 0 { break }
            at = nodes[Int(at)].parent
        }
    }

    private mutating func markIncomplete(_ id: NodeID) {
        var at = id
        while !nodes[Int(at)].flags.contains(.incomplete) {
            nodes[Int(at)].flags.insert(.incomplete)
            if at == 0 { break }
            at = nodes[Int(at)].parent
        }
    }

    private struct Growth {
        let bytes, allocated: UInt64
        let files, folders, modified: UInt32
    }

    /// Counts what one folder holds for it and everything around it.
    private mutating func grow(_ id: NodeID, _ growth: Growth) {
        var at = Int(id)
        while true {
            nodes[at].bytes += growth.bytes
            nodes[at].allocated += growth.allocated
            nodes[at].files += growth.files
            nodes[at].folders += growth.folders
            nodes[at].modified = max(nodes[at].modified, growth.modified)
            if at == 0 { break }
            at = Int(nodes[at].parent)
        }
    }

    /// Whether `id` is `folder` or lies below it. False for an id that is not in the tree.
    func isWithin(_ id: NodeID, _ folder: NodeID) -> Bool {
        guard Int(id) < nodes.count else { return false }
        var at = id
        while at != folder && at != 0 { at = nodes[Int(at)].parent }
        return at == folder
    }

    /// The final picture. It shares storage with the builder, which must not be used afterwards.
    func finished() -> DiskSnapshot {
        DiskSnapshot(rootPath: rootPath, nodes: nodes, names: names, candidates: candidates,
                     unreadable: unreadable, started: started, recipe: recipe)
    }

    /// A picture of a tree that is still growing. The storage is copied here, so that the cost
    /// is paid and measured now rather than on the next change.
    func snapshot() -> DiskSnapshot {
        DiskSnapshot(rootPath: rootPath, nodes: Self.copy(nodes), names: Self.copy(names),
                     candidates: candidates, unreadable: unreadable, started: started)
    }

    /// Capacities are powers of two, so that malloc can reuse the block of an earlier copy.
    /// With a new size each time, freed copies stay resident and add up to hundreds of MB.
    private static func copy<T>(_ source: [T]) -> [T] {
        var out: [T] = []
        out.reserveCapacity(1 << (Int.bitWidth - max(source.count - 1, 1).leadingZeroBitCount))
        out.append(contentsOf: source)
        return out
    }
}
