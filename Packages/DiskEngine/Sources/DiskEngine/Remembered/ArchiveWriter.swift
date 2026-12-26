import CryptoKit
import Foundation

/// Appends little-endian values.
struct ByteWriter {
    var bytes: [UInt8] = []

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func put(_ text: String) {
        put(UInt32(text.utf8.count))
        bytes.append(contentsOf: text.utf8)
    }
}

/// The tree without the removed nodes, numbered again in the same order.
private struct LiveTree {
    var nodes: [Node] = []
    var names: [UInt8] = []
    var candidates: [UInt32] = []
    var recipe: ScanRecipe?

    init(_ snapshot: DiskSnapshot) {
        let old = snapshot.nodes
        var ids = [UInt32](repeating: 0, count: old.count)
        var live: UInt32 = 0
        for index in old.indices where !old[index].flags.contains(.removed) {
            ids[index] = live
            live += 1
        }
        nodes.reserveCapacity(Int(live))
        names.reserveCapacity(snapshot.names.count)
        for var node in old where !node.flags.contains(.removed) {
            let start = Int(node.nameAt)
            node.nameAt = UInt32(names.count)
            names.append(contentsOf: snapshot.names[start..<start + Int(node.nameLength)])
            node.parent = ids[Int(node.parent)]
            node.firstChild = ids[Int(node.firstChild)]
            node.nextSibling = ids[Int(node.nextSibling)]
            nodes.append(node)
        }
        candidates = snapshot.candidates.compactMap {
            old[Int($0)].flags.contains(.removed) ? nil : ids[Int($0)]
        }
        recipe = snapshot.recipe.map { kept in
            var out = kept
            out.nodes = old.indices.filter { !old[$0].flags.contains(.removed) }.map { kept.nodes[$0] }
            func renumbered<T>(_ source: [NodeID: T]) -> [NodeID: T] {
                var moved: [NodeID: T] = [:]
                for (id, value) in source where !old[Int(id)].flags.contains(.removed) { moved[ids[Int(id)]] = value }
                return moved
            }
            out.big = renumbered(kept.big)
            out.small = renumbered(kept.small)
            return out
        }
    }
}

extension RememberedScan {
    /// One record, without padding.
    static let nodeSize = 3 * 8 + 7 * 4 + 4 * 2 + 1

    /// The whole file: magic, version, contents and a checksum over all of it.
    public func data(volumes: VolumeIdentifiers = .mounted()) -> Data {
        data(version: Self.formatVersion, volumes: volumes)
    }

    /// Version 1 has no recipe. It is written only by tests.
    func data(version: UInt32, volumes: VolumeIdentifiers = .mounted()) -> Data {
        let tree = LiveTree(snapshot)
        var out = ByteWriter()
        out.bytes.reserveCapacity(tree.nodes.count * Self.nodeSize + tree.names.count + 4096)
        out.bytes.append(contentsOf: Self.magic)
        out.put(version)
        writeFacts(&out)
        var devices: [Int32: UInt16] = [:]
        var order: [Int32] = []
        let shared = version < 2 ? [] : tree.recipe.map {
            $0.big.values.map(\.space.device) + $0.small.values.joined().map(\.space.device)
        } ?? []
        for device in tree.nodes.map(\.device) + shared where devices[device] == nil {
            devices[device] = UInt16(clamping: order.count)
            order.append(device)
        }
        writeTables(&out, devices: order, volumes: volumes)
        if version >= 2 { writeRecipe(&out, tree.recipe, devices: devices) }
        out.put(UInt32(tree.nodes.count))
        out.put(UInt64(tree.names.count))
        out.put(UInt32(tree.candidates.count))
        writeNodes(&out, tree.nodes, devices: devices)
        out.bytes.append(contentsOf: tree.names)
        for candidate in tree.candidates { out.put(candidate) }
        out.bytes.append(contentsOf: SHA256.hash(data: out.bytes))
        return Data(out.bytes)
    }

    private func writeFacts(_ out: inout ByteWriter) {
        out.put(snapshot.rootPath)
        out.put(Int64(snapshot.started.seconds))
        out.put(Int64(snapshot.started.nanoseconds))
        out.put(finished.timeIntervalSinceReferenceDate.bitPattern)
        out.put(UInt64(snapshot.unreadableCount))
        out.put(UInt8(volume == nil ? 0 : 1))
        guard let volume else { return }
        out.put(volume.total)
        out.put(volume.free)
        out.put(volume.freeWithPurgeable)
        out.put(volume.name)
    }

    private func writeTables(_ out: inout ByteWriter, devices: [Int32], volumes: VolumeIdentifiers) {
        out.put(UInt32(devices.count))
        for device in devices {
            let uuid = volumes.uuid(device)
            out.put(UInt8(uuid == nil ? 0 : 1))
            withUnsafeBytes(of: (uuid ?? UUID()).uuid) { out.bytes.append(contentsOf: $0) }
        }
        out.put(UInt32(Category.allCases.count))
        for category in Category.allCases { out.put(category.rawValue) }
    }

    private func writeRecipe(_ out: inout ByteWriter, _ recipe: ScanRecipe?, devices: [Int32: UInt16]) {
        out.put(UInt8(recipe == nil ? 0 : 1))
        guard let recipe else { return }
        out.put(recipe.origin.eventID)
        out.put(UInt8(recipe.origin.volumeEvents == nil ? 0 : 1))
        withUnsafeBytes(of: (recipe.origin.volumeEvents ?? UUID()).uuid) { out.bytes.append(contentsOf: $0) }
        out.put(recipe.origin.build)
        out.put(recipe.origin.lastFull.timeIntervalSinceReferenceDate.bitPattern)
        out.put(recipe.uncertain)
        out.put(UInt32(recipe.nodes.count))
        for node in recipe.nodes {
            out.put(node.loose)
            out.put(node.allocated)
            out.put(node.changedAt)
            out.put(node.ownModified)
            out.put(node.files)
            out.put(node.modified)
            out.put(node.links)
            out.put(node.marks.rawValue)
            out.put(node.state.rawValue)
        }
        // Sorted, so that the same scan is always written the same way.
        func write(_ list: [(NodeID, SharedEntry)]) {
            out.put(UInt32(list.count))
            for (id, entry) in list {
                out.put(id)
                out.put(devices[entry.space.device] ?? 0)
                out.put(entry.space.id)
                out.put(entry.bytes)
                out.put(entry.names)
            }
        }
        write(recipe.big.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
        write(recipe.small.sorted { $0.key < $1.key }.flatMap { folder, entries in entries.map { (folder, $0) } })
    }

    private func writeNodes(_ out: inout ByteWriter, _ nodes: [Node], devices: [Int32: UInt16]) {
        let categories = Dictionary(uniqueKeysWithValues: Category.allCases.enumerated().map {
            ($0.element, UInt8($0.offset + 1))
        })
        for node in nodes {
            out.put(node.bytes)
            out.put(node.inode)
            out.put(node.allocated)
            out.put(node.parent)
            out.put(node.firstChild)
            out.put(node.nextSibling)
            out.put(node.nameAt)
            out.put(node.files)
            out.put(node.folders)
            out.put(node.modified)
            out.put(node.nameLength)
            out.put(node.marks.rawValue)
            out.put(node.flags.rawValue)
            out.put(devices[node.device] ?? 0)
            out.put(node.category.flatMap { categories[$0] } ?? 0)
        }
    }
}
