import DiskEngine
import DiskInsight
import Foundation

/// Lets the map read a disk snapshot.
struct SnapshotSource: MapSource {
    let snapshot: DiskSnapshot

    func mapBytes(of id: UInt32) -> UInt64 { snapshot.info(id)?.bytes ?? 0 }

    func mapChildren(of id: UInt32) -> [MapItem] {
        snapshot.children(of: id).map { MapItem(id: $0.id, bytes: $0.bytes, isFolder: $0.kind == .folder) }
    }
}

extension NodeInfo {
    /// Safe or check first, and nil for everything else.
    var flaggedVerdict: Verdict? { assessment.flatMap { $0.verdict == .keep ? nil : $0.verdict } }
}

/// What the flagged folders hold, counting what is inside another one only once.
struct Freeable: Equatable, Sendable {
    var safe: UInt64 = 0
    var check: UInt64 = 0

    var total: UInt64 { safe + check }

    /// `trail` leads from the root to the item itself.
    static func of(_ items: [(verdict: Verdict, bytes: UInt64, trail: [NodeID])]) -> Freeable {
        let listed = Set(items.compactMap { $0.trail.last })
        return items.filter { !$0.trail.dropLast().contains(where: listed.contains) }
            .reduce(into: Freeable()) { sum, item in
                if item.verdict == .safe { sum.safe += item.bytes } else { sum.check += item.bytes }
            }
    }
}

/// Everything the screens show for one folder, derived off the main thread.
struct MapData: Sendable {
    /// Tells one layout from another without comparing its blocks.
    let stamp = UUID()
    var node: NodeID = 0
    var info: NodeInfo?
    var layout = MapLayout(source: EmptySource(), root: 0)
    var children: [NodeInfo] = []
    var looseBytes: UInt64 = 0
    var problems: [NodeInfo] = []
    /// Block ids of flagged folders and everything inside them, with the nearest one's verdict.
    var verdicts: [String: Verdict] = [:]
    /// The verdict of the flagged folder that holds the one shown, or of that one itself.
    var inherited: Verdict?
    var freeable = Freeable()
    /// The blocks by id, so that the one under the pointer is found at once.
    var blocks: [String: MapBlock] = [:]
    /// The listed problems and why some cannot be removed, worked out here so that rows need not.
    var items: [NodeID: SuggestedItem] = [:]
    var refusals: [NodeID: String] = [:]
    /// The names of the blocks, for their labels.
    var names: [String: String] = [:]
    /// Where each problem is, short enough to tell items of one name apart.
    var locations: [NodeID: String] = [:]
    /// False until the first layout of a scan has been made.
    var isComplete: Bool { info != nil }

    init() {}

    /// `isFinal` is false while the scan runs, when nothing is flagged yet.
    init(snapshot: DiskSnapshot, node: NodeID, fill: Double, isFinal: Bool = true) {
        self.node = node
        info = snapshot.info(node)
        layout = MapLayout(source: SnapshotSource(snapshot: snapshot), root: node, fill: fill)
        children = snapshot.children(of: node)
        looseBytes = snapshot.looseBytes(of: node)
        problems = isFinal ? snapshot.problems(in: node) : []
        locations = ShortLocation.all(problems.map { found in
            (found.id, snapshot.ancestors(of: found.id).compactMap { snapshot.info($0)?.name })
        })
        blocks = Dictionary(layout.blocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        names = Dictionary(layout.blocks.compactMap { block in
            block.node.flatMap { snapshot.info($0) }.map { (block.id, DisplayText.escaped($0.name)) }
        }, uniquingKeysWith: { first, _ in first })
        guard isFinal else { return }
        freeable = Freeable.of(problems.compactMap { found in
            found.flaggedVerdict.map { ($0, found.bytes, snapshot.ancestors(of: found.id)) }
        })
        markBlocks(from: snapshot)
        prepare(from: snapshot)
    }

    private mutating func prepare(from snapshot: DiskSnapshot) {
        for found in problems {
            items[found.id] = SuggestedItem(found, in: snapshot)
            if case .failure(let reason) = DiskEngine.Collection()
                .adding(found.id, from: snapshot, scanComplete: true) {
                refusals[found.id] = reason.errorDescription
            }
        }
    }

    /// The verdict shown for an item of this folder.
    func verdict(of info: NodeInfo) -> Verdict? { info.flaggedVerdict ?? inherited }

    /// The nearest flagged folder above a block decides its verdict.
    private mutating func markBlocks(from snapshot: DiskSnapshot) {
        inherited = snapshot.ancestors(of: node).reversed().lazy
            .compactMap { snapshot.info($0)?.flaggedVerdict }.first
        var marked: [NodeID: Verdict] = [:]
        marked[node] = inherited
        // Parents come before their children in the layout.
        for block in layout.blocks {
            let own = block.node.flatMap { snapshot.info($0)?.flaggedVerdict }
            guard let verdict = own ?? marked[block.parent] else { continue }
            verdicts[block.id] = verdict
            if let id = block.node { marked[id] = verdict }
        }
    }

    private struct EmptySource: MapSource {
        func mapBytes(of id: UInt32) -> UInt64 { 0 }
        func mapChildren(of id: UInt32) -> [MapItem] { [] }
    }
}

/// Sizes of a scanned volume, including what the scan could not account for.
struct VolumeSpace: Sendable {
    let volume: VolumeInfo
    let scanned: UInt64

    var used: UInt64 { volume.total - min(volume.free, volume.total) }
    var hidden: UInt64 { used > scanned ? used - scanned : 0 }

    /// The share of the ring in use, so that free space is the only gap.
    var fill: Double { min(Double(used) / Double(max(volume.total, 1)), 1) }
}

enum Facts {
    static func make(_ id: NodeID, in snapshot: DiskSnapshot) -> FolderFacts? {
        guard let info = snapshot.info(id) else { return nil }
        let path = snapshot.path(of: id) ?? snapshot.rootPath + "/.../" + info.name
        return FolderFacts(
            path: path, isFolder: info.kind == .folder, bytes: info.bytes, files: info.fileCount,
            folders: info.folderCount, modified: info.modified, verdict: info.assessment?.verdict.rawValue,
            reason: info.assessment?.reason,
            children: snapshot.children(of: id).prefix(20).map { (name: $0.name, bytes: $0.bytes) },
            flagged: flagged(in: id, of: snapshot))
    }

    /// The largest flagged folders below `scope`, by their paths relative to it.
    private static func flagged(in scope: NodeID, of snapshot: DiskSnapshot) -> [FlaggedFolder] {
        let found = snapshot.problems(in: scope).lazy.compactMap { info -> FlaggedFolder? in
            // A name that cannot be written exactly could not be matched again.
            guard info.id != scope, snapshot.path(of: info.id) != nil, let verdict = info.assessment?.verdict
            else { return nil }
            let names = snapshot.ancestors(of: info.id).drop { $0 != scope }.dropFirst()
                .compactMap { snapshot.info($0)?.name }
            return FlaggedFolder(path: names.joined(separator: "/"), bytes: info.bytes,
                                 category: info.assessment?.category?.label, verdict: verdict.rawValue)
        }
        return Array(found.prefix(20))
    }
}
