import CryptoKit
import Foundation
import Testing
@testable import DiskEngine

private let volume = VolumeInfo(url: URL(fileURLWithPath: "/"), name: "Disk", total: 1000, free: 400,
                                freeWithPurgeable: 500)
private let finished = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

func archive(_ snapshot: DiskSnapshot, _ volumes: VolumeIdentifiers = .mounted()) -> Data {
    RememberedScan(snapshot: snapshot, finished: finished, volume: volume).data(volumes: volumes)
}

func reload(_ snapshot: DiskSnapshot) throws -> DiskSnapshot {
    try RememberedScan(data: archive(snapshot)).snapshot
}

/// Writes a fresh checksum, so that only the change itself can be refused.
private func signed(_ data: Data) -> Data {
    let body = data.dropLast(32)
    return Data(body) + Data(SHA256.hash(data: body))
}

private func refused(_ data: Data) -> Bool {
    (try? RememberedScan(data: data)) == nil
}

private func tree(_ fx: Fixture) async throws -> DiskSnapshot {
    try fx.file("project/package.json", size: 100)
    try fx.file("project/node_modules/lib/big.bin", size: 2_000_000)
    try fx.file("media/movie.bin", size: 3_000_000)
    try fx.file("media/deep/small", size: 10)
    try fx.file("repo/.git/HEAD", size: 10)
    try fx.file("repo/data", size: 1_500_000)
    try fx.file("locked/x")
    #expect(chmod(fx.path("locked"), 0) == 0)
    return try await fx.scan()
}

private func compare(_ a: DiskSnapshot, _ b: DiskSnapshot, _ x: NodeID = 0, _ y: NodeID = 0) throws {
    let left = try #require(a.info(x)), right = try #require(b.info(y))
    #expect(left.name == right.name && left.kind == right.kind && left.bytes == right.bytes)
    #expect(left.fileCount == right.fileCount && left.folderCount == right.folderCount)
    #expect(left.modified == right.modified && left.isIncomplete == right.isIncomplete)
    #expect(left.assessment == right.assessment)
    #expect(a.path(of: x) == b.path(of: y) && a.identity(of: x) == b.identity(of: y))
    #expect(a.contents(of: x) == b.contents(of: y))
    let lefts = a.children(of: x), rights = b.children(of: y)
    #expect(lefts.map(\.name) == rights.map(\.name))
    for (l, r) in zip(lefts, rights) { try compare(a, b, l.id, r.id) }
}

@Suite struct RememberedScanTests {
    @Test func roundTripIsEqual() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        let loaded = try RememberedScan(data: archive(snapshot))
        try compare(snapshot, loaded.snapshot)
        #expect(loaded.snapshot.isRemembered && !snapshot.isRemembered)
        #expect(loaded.snapshot.unreadableCount == 1 && snapshot.unreadableCount == 1)
        #expect(loaded.snapshot.problems(in: 0).map(\.name) == snapshot.problems(in: 0).map(\.name))
        #expect(loaded.finished == finished && loaded.rootIsUnchanged)
        let kept = try #require(loaded.volume)
        #expect(kept.name == "Disk" && kept.total == 1000 && kept.free == 400 && kept.freeWithPurgeable == 500)
    }

    @Test func nonUTF8NamesKeepTheirBytes() throws {
        var listing = Listing()
        listing.addKid(name: [0x66, 0xFF, 0x6F] as [UInt8], isFolder: true)
        var builder = TreeBuilder(rootPath: "/made-up", protected: .none)
        _ = builder.add(listing, to: 0)
        let loaded = try reload(builder.finished())
        let child = try #require(loaded.children(of: 0).first)
        #expect(Array(loaded.names) == [0x66, 0xFF, 0x6F])
        #expect(loaded.path(of: child.id) == nil)
    }

    @Test func removedItemsStayGone() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        let media = try #require(snapshot.node("media"))
        let after = snapshot.removing(media.id)
        let loaded = try reload(after)
        #expect(loaded.node("media") == nil)
        #expect(loaded.nodes.count < snapshot.nodes.count)
        try compare(after, loaded)
        #expect(!Array(loaded.names).contains(subsequence: Array("movie.bin".utf8)))
    }

    @Test func aChangedRootIsNotOffered() async throws {
        let fx = try Fixture()
        try fx.file("root/a", size: 10)
        let data = archive(try await fx.scan("root"))
        try #expect(RememberedScan(data: data).rootIsUnchanged)
        try FileManager.default.removeItem(atPath: fx.path("root"))
        try #expect(!RememberedScan(data: data).rootIsUnchanged)
        try fx.folder("root")
        try #expect(!RememberedScan(data: data).rootIsUnchanged)
    }

    @Test func damagedFilesAreRefused() async throws {
        let fx = try Fixture()
        let data = archive(try await tree(fx))
        for length in [0, 1, 8, 11, 12, 40, 44, 100, data.count / 2, data.count - 33, data.count - 1] {
            #expect(refused(Data(data.prefix(length))))
            if length > 44 { #expect(refused(signed(Data(data.prefix(length))))) }
        }
        #expect(refused(data + Data([0])))
        #expect(refused(signed(data.dropLast(32) + Data(count: 33))))
        for at in stride(from: 0, to: data.count, by: 7) {
            var flipped = data
            flipped[at] ^= 0x10
            #expect(refused(flipped))
            // With a matching checksum it may load, but never crash.
            if let loaded = try? RememberedScan(data: signed(flipped)) {
                _ = loaded.snapshot.problems(in: 0)
                for id in loaded.snapshot.nodes.indices { _ = loaded.snapshot.path(of: NodeID(id)) }
            }
        }
        var version = data
        version[8] = 3
        #expect(throws: ArchiveError.wrongVersion) { try RememberedScan(data: signed(version)) }
    }

    @Test func impossibleTreesAreRefused() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        let child = Int(snapshot.nodes[0].firstChild)
        let changes: [(inout [Node]) -> Void] = [
            { $0[child].nextSibling = UInt32(child) }, { $0[child].nextSibling = 9999 },
            { $0[child].firstChild = UInt32(child) }, { $0[0].firstChild = 0 },
            { $0[child].parent = UInt32(child) }, { $0[child].parent = 9999 },
            { $0[child].nameAt = .max }, { $0[child].nameLength = .max },
            { $0[child].bytes = .max }, { $0[0].bytes = .max },
            { $0[child].folders = .max }, { $0[child].flags.insert(.removed) },
        ]
        for change in changes {
            var nodes = snapshot.nodes
            change(&nodes)
            let bad = DiskSnapshot(rootPath: snapshot.rootPath, nodes: nodes, names: snapshot.names,
                                   candidates: snapshot.candidates, unreadable: 0, started: snapshot.started)
            #expect(refused(badArchive(bad)))
        }
        var data = archive(snapshot)
        data.replaceSubrange(data.count - 36..<data.count - 32, with: [0xFF, 0xFF, 0, 0])
        #expect(refused(signed(data)))
    }

    /// The writer renumbers links, so bad ones are written over a good file.
    private func badArchive(_ snapshot: DiskSnapshot) -> Data {
        var out = ByteWriter()
        let good = archive(DiskSnapshot(rootPath: snapshot.rootPath, nodes: [snapshot.nodes[0].alone],
                                        names: [], candidates: [], unreadable: 0, started: snapshot.started))
        // Everything before the counts, which are followed by the one record.
        let head = good.count - 32 - RememberedScan.nodeSize - 16
        out.bytes = [UInt8](good.prefix(head))
        out.put(UInt32(snapshot.nodes.count))
        out.put(UInt64(snapshot.names.count))
        out.put(UInt32(0))
        for node in snapshot.nodes {
            out.put(node.bytes); out.put(node.inode); out.put(node.allocated)
            for value in [node.parent, node.firstChild, node.nextSibling, node.nameAt, node.files,
                          node.folders, node.modified] { out.put(value) }
            for value in [node.nameLength, node.marks.rawValue, node.flags.rawValue, 0] { out.put(value) }
            out.put(UInt8(0))
        }
        out.bytes.append(contentsOf: snapshot.names)
        return signed(Data(out.bytes) + Data(count: 32))
    }

    @Test func theUnchangedHandWrittenTreeLoads() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        #expect(!refused(badArchive(snapshot)))
    }

    /// A failure here means the meaning of saved values changed: raise `formatVersion`.
    @Test func formatVersionMatchesTheRawValues() {
        #expect(RememberedScan.formatVersion == 2)
        let flags: [NodeFlags] = [.folder, .incomplete, .project, .inside, .flagged, .protectedSubtree,
                                  .protectedExact, .checkout, .containsKeep, .removed, .deviceSupport]
        #expect(flags.map(\.rawValue) == [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024])
        let marks: [Marks] = [.git, .cargo, .package, .venv, .cacheTag, .pubspec, .gradle, .maven, .podfile,
                              .cmakeCache, .gitHead, .gitRefs, .gitObjects, .cargoNonFile]
        #expect(marks.map(\.rawValue) == [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 2048, 4096, 8192, 16384])
        #expect(Category.allCases.map { "\($0.rawValue):\($0.verdict.rawValue)" } == [
            "node:safe", "rust:safe", "web:safe", "python:checkFirst", "go:safe", "java:safe", "flutter:safe",
            "cpp:safe", "terraform:safe", "packages:safe", "xcode:safe", "models:checkFirst",
            "caches:checkFirst", "trash:checkFirst",
        ])
    }
}

private extension Node {
    var alone: Node {
        var copy = self
        copy.firstChild = 0
        return copy
    }
}

private extension Array where Element == UInt8 {
    func contains(subsequence: [UInt8]) -> Bool {
        indices.contains { self[$0...].starts(with: subsequence) }
    }
}
