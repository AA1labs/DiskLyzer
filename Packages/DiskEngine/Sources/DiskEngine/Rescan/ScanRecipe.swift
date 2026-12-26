import Foundation

/// A shared file as one folder holds it.
struct SharedEntry: Hashable, Sendable {
    let space: SharedSpace
    let bytes: UInt64
    /// How many names the file system says share the space.
    let names: UInt32
}

struct ListingState: OptionSet, Hashable, Sendable {
    var rawValue: UInt8

    static let denied = ListingState(rawValue: 1)
    static let skipped = ListingState(rawValue: 2)
    static let mounted = ListingState(rawValue: 4)
    /// Something was removed from the folder's listing since it was read.
    static let stale = ListingState(rawValue: 8)
}

/// What a folder's listing held and its node does not. For a file only `links` is set.
struct NodeRecipe: Equatable, Sendable {
    var loose: UInt64 = 0
    var allocated: UInt64 = 0
    /// The folder's status change and modification times, as its parent listed them.
    var changedAt: Int64 = 0
    var ownModified: UInt32 = 0
    /// Of the files directly inside.
    var files: UInt32 = 0
    var modified: UInt32 = 0
    var links: UInt32 = 0
    var marks = Marks(rawValue: 0)
    var state = ListingState(rawValue: 0)
}

/// Where and when a scan was made, which decides whether it can be built upon.
struct ScanOrigin: Equatable, Sendable {
    /// The last file system event before the scan began.
    var eventID: UInt64 = 0
    var volumeEvents: UUID?
    var build = ""
    /// When the last scan that read every folder was made.
    var lastFull = Date(timeIntervalSinceReferenceDate: 0)
}

/// Enough to rebuild every folder's listing without reading it.
struct ScanRecipe: Equatable, Sendable {
    var origin = ScanOrigin()
    /// By node id.
    var nodes: [NodeRecipe] = [NodeRecipe()]
    /// Shared files with a node, by the file's id.
    var big: [NodeID: SharedEntry] = [:]
    /// Shared files without one, by the folder's id.
    var small: [NodeID: [SharedEntry]] = [:]
    /// Bytes that may be counted twice, gathered over rescans.
    var uncertain: UInt64 = 0
}

extension DiskSnapshot {
    /// The children in the order they were listed, which is the order their ids were given.
    func listed(_ id: NodeID) -> [NodeID] {
        var out: [NodeID] = []
        var next = nodes[Int(id)].firstChild
        while next != 0 {
            out.append(next)
            next = nodes[Int(next)].nextSibling
        }
        return out.reversed()
    }

    func nameSlice(_ id: NodeID) -> ArraySlice<UInt8> {
        let node = nodes[Int(id)]
        return names[Int(node.nameAt)..<Int(node.nameAt) + Int(node.nameLength)]
    }

    /// The shared files directly in the folder `id`, and whether each has a node.
    func sharedEntries(in id: NodeID) -> [(entry: SharedEntry, isBig: Bool)] {
        guard let recipe else { return [] }
        return (recipe.small[id] ?? []).map { ($0, false) }
            + listed(id).compactMap { child in recipe.big[child].map { ($0, true) } }
    }

    /// The listing of the folder `id` as it was read, and the id of each kid.
    func listing(for id: NodeID) -> (listing: Listing, kids: [NodeID])? {
        guard let recipe else { return nil }
        let record = recipe.nodes[Int(id)]
        var listing = Listing()
        listing.loose = record.loose
        listing.allocated = record.allocated
        listing.files = record.files
        listing.modified = record.modified
        listing.marks = record.marks
        listing.smallShared = recipe.small[id] ?? []
        let ids = listed(id)
        for child in ids {
            let node = nodes[Int(child)]
            let isFolder = node.flags.contains(.folder)
            listing.addKid(name: nameSlice(child), isFolder: isFolder)
            let at = listing.kids.count - 1
            listing.kids[at].device = node.device
            listing.kids[at].inode = node.inode
            if isFolder {
                listing.kids[at].modified = recipe.nodes[Int(child)].ownModified
                listing.kids[at].changedAt = recipe.nodes[Int(child)].changedAt
            } else {
                listing.kids[at].bytes = node.allocated
                listing.kids[at].modified = node.modified
                listing.kids[at].links = recipe.nodes[Int(child)].links
                listing.kids[at].shared = recipe.big[child]?.space
                listing.kids[at].names = recipe.big[child]?.names ?? 0
            }
        }
        return (listing, ids)
    }
}
