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
    /// Safe or check first.
    var isProblem: Bool { assessment.map { $0.verdict != .keep } ?? false }
}

/// Everything the screens show for one folder, derived off the main thread.
struct MapData: Sendable {
    var node: NodeID = 0
    var info: NodeInfo?
    var layout = MapLayout(source: EmptySource(), root: 0)
    var children: [NodeInfo] = []
    var looseBytes: UInt64 = 0
    var problems: [NodeInfo] = []
    /// Block ids of flagged folders and everything inside them.
    var flagged: Set<String> = []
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
        guard isFinal else { return }
        let inside = snapshot.ancestors(of: node).contains { snapshot.info($0)?.isProblem ?? false }
        var marked: Set<NodeID> = inside ? [node] : []
        // Parents come before their children in the layout.
        for block in layout.blocks {
            let own = block.node.flatMap { snapshot.info($0)?.isProblem } ?? false
            if own || marked.contains(block.parent) {
                flagged.insert(block.id)
                if let id = block.node { marked.insert(id) }
            }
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
