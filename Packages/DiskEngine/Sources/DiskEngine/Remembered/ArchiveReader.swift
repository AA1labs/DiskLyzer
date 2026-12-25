import CryptoKit
import Foundation

/// Reads little-endian values and refuses to leave the buffer.
struct ByteReader {
    let buffer: UnsafeRawBufferPointer
    var at = 0

    var remaining: Int { buffer.count - at }

    mutating func get<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
        guard remaining >= MemoryLayout<T>.size else { throw ArchiveError.damaged }
        defer { at += MemoryLayout<T>.size }
        return T(littleEndian: buffer.loadUnaligned(fromByteOffset: at, as: T.self))
    }

    mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, count <= remaining else { throw ArchiveError.damaged }
        defer { at += count }
        return UnsafeRawBufferPointer(rebasing: buffer[at..<at + count])
    }

    /// Room for `count` records of `size` bytes, checked before anything is allocated.
    func require(_ count: Int, of size: Int) throws {
        let (needed, overflow) = count.multipliedReportingOverflow(by: size)
        guard count >= 0, !overflow, needed <= remaining else { throw ArchiveError.damaged }
    }

    mutating func string() throws -> String {
        let count = Int(try get(UInt32.self))
        guard let text = String(bytes: try take(count), encoding: .utf8) else { throw ArchiveError.damaged }
        return text
    }
}

private struct Facts {
    let rootPath: String
    let started: Stamp
    let finished: Date
    let unreadable: Int
    let volume: VolumeInfo?
}

private struct Tables {
    var devices: [Int32] = []
    var categories: [Category] = []
}

extension RememberedScan {
    /// The file is not trusted. Anything wrong in it is an error.
    public init(data: Data, volumes: VolumeIdentifiers = .mounted()) throws {
        self = try data.withUnsafeBytes { try Self.read($0, volumes: volumes) }
    }

    private static func read(_ all: UnsafeRawBufferPointer, volumes: VolumeIdentifiers) throws -> RememberedScan {
        let digestSize = SHA256.byteCount
        guard all.count >= magic.count + 4 + digestSize, all.prefix(magic.count).elementsEqual(magic)
        else { throw ArchiveError.notAScan }
        let body = UnsafeRawBufferPointer(rebasing: all[..<(all.count - digestSize)])
        var reader = ByteReader(buffer: body, at: magic.count)
        guard try reader.get(UInt32.self) == formatVersion else { throw ArchiveError.wrongVersion }
        var hash = SHA256()
        hash.update(bufferPointer: body)
        guard hash.finalize().elementsEqual(all.suffix(digestSize)) else { throw ArchiveError.damaged }

        let facts = try readFacts(&reader)
        let tables = try readTables(&reader, volumes: volumes)
        let nodeCount = Int(try reader.get(UInt32.self))
        let nameCount = try reader.get(UInt64.self)
        let candidateCount = Int(try reader.get(UInt32.self))
        let nodes = try readNodes(&reader, count: nodeCount, tables: tables)
        guard nameCount <= UInt64(reader.remaining) else { throw ArchiveError.damaged }
        let names = [UInt8](try reader.take(Int(nameCount)))
        try reader.require(candidateCount, of: 4)
        let candidates = try (0..<candidateCount).map { _ in try reader.get(UInt32.self) }
        guard reader.remaining == 0 else { throw ArchiveError.damaged }
        try ArchiveCheck.tree(nodes, names: names, candidates: candidates)

        var snapshot = DiskSnapshot(rootPath: facts.rootPath, nodes: nodes, names: names,
                                    candidates: candidates, unreadable: facts.unreadable,
                                    started: facts.started)
        snapshot.isRemembered = true
        return RememberedScan(snapshot: snapshot, finished: facts.finished, volume: facts.volume)
    }

    private static func readFacts(_ reader: inout ByteReader) throws -> Facts {
        let rootPath = try reader.string()
        try ArchiveCheck.rootPath(rootPath)
        let seconds = try reader.get(Int64.self)
        let nanoseconds = try reader.get(Int64.self)
        let finished = Double(bitPattern: try reader.get(UInt64.self))
        let unreadable = try reader.get(UInt64.self)
        guard finished.isFinite, abs(finished) < 1e11, unreadable <= UInt64(UInt32.max)
        else { throw ArchiveError.damaged }
        var volume: VolumeInfo?
        if try reader.get(UInt8.self) != 0 { volume = try readVolume(&reader, rootPath: rootPath) }
        return Facts(
            rootPath: rootPath, started: Stamp(seconds: Int(seconds), nanoseconds: Int(nanoseconds)),
            finished: Date(timeIntervalSinceReferenceDate: finished), unreadable: Int(unreadable),
            volume: volume)
    }

    private static func readVolume(_ reader: inout ByteReader, rootPath: String) throws -> VolumeInfo {
        let total = try reader.get(UInt64.self)
        let free = try reader.get(UInt64.self)
        let purgeable = try reader.get(UInt64.self)
        let name = try reader.string()
        guard max(total, free, purgeable) <= ArchiveCheck.sizeLimit else { throw ArchiveError.damaged }
        return VolumeInfo(url: URL(fileURLWithPath: rootPath, isDirectory: true), name: name, total: total,
                          free: free, freeWithPurgeable: purgeable)
    }

    private static func readTables(_ reader: inout ByteReader, volumes: VolumeIdentifiers) throws -> Tables {
        var tables = Tables()
        let deviceCount = Int(try reader.get(UInt32.self))
        try reader.require(deviceCount, of: 17)
        for _ in 0..<deviceCount {
            let known = try reader.get(UInt8.self) != 0
            let uuid = try reader.take(16).loadUnaligned(as: uuid_t.self)
            let device = known ? volumes.device(UUID(uuid: uuid)) : nil
            tables.devices.append(device ?? VolumeIdentifiers.unknownDevice)
        }
        let categoryCount = Int(try reader.get(UInt32.self))
        guard categoryCount < 255 else { throw ArchiveError.damaged }
        for _ in 0..<categoryCount {
            guard let category = Category(rawValue: try reader.string()) else { throw ArchiveError.damaged }
            tables.categories.append(category)
        }
        return tables
    }

    private static func readNodes(_ reader: inout ByteReader, count: Int, tables: Tables) throws -> [Node] {
        try reader.require(count, of: nodeSize)
        var nodes: [Node] = []
        nodes.reserveCapacity(count)
        for _ in 0..<count {
            var node = Node()
            node.bytes = try reader.get()
            node.inode = try reader.get()
            node.allocated = try reader.get()
            node.parent = try reader.get()
            node.firstChild = try reader.get()
            node.nextSibling = try reader.get()
            node.nameAt = try reader.get()
            node.files = try reader.get()
            node.folders = try reader.get()
            node.modified = try reader.get()
            node.nameLength = try reader.get()
            node.marks = Marks(rawValue: try reader.get())
            node.flags = NodeFlags(rawValue: try reader.get())
            let device = Int(try reader.get(UInt16.self))
            let category = Int(try reader.get(UInt8.self))
            guard device < tables.devices.count, category <= tables.categories.count
            else { throw ArchiveError.damaged }
            node.device = tables.devices[device]
            node.category = category == 0 ? nil : tables.categories[category - 1]
            nodes.append(node)
        }
        return nodes
    }
}
