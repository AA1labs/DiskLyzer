import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private final class Trashed: Sendable {
    private let moved = Mutex<[String]>([])
    var paths: [String] { moved.withLock { $0 } }

    func cleaner() -> Cleaner {
        Cleaner(trash: { url in
            self.moved.withLock { $0.append(url.path) }
            return nil
        })
    }
}

@Suite struct RememberedRemovalTests {
    private func item(_ path: String, in snapshot: DiskSnapshot) throws -> CollectedItem {
        let id = try #require(snapshot.node(path)).id
        return try #require(try DiskEngine.Collection().adding(id, from: snapshot, scanComplete: true).get()
            .items.first)
    }

    private func made(_ fx: Fixture) async throws -> DiskSnapshot {
        try fx.file("folder/sub/a", size: 5000)
        try fx.file("folder/sub/b", size: 5000)
        try fx.file("big.bin", size: 2_000_000)
        try await Task.sleep(for: .milliseconds(20))
        return try await fx.scan()
    }

    private func change(_ kind: String, _ fx: Fixture) async throws {
        try await Task.sleep(for: .milliseconds(20))
        switch kind {
        case "added": try fx.file("folder/sub/c", size: 5000)
        case "deleted": try FileManager.default.removeItem(atPath: fx.path("folder/sub/a"))
        case "edited": try fx.write("folder/sub/a", String(repeating: "x", count: 5000))
        default: break
        }
    }

    @Test func anUnchangedFolderAndFileMoveToTheTrash() async throws {
        let fx = try Fixture()
        let loaded = try reload(try await made(fx))
        let items = [try item("folder", in: loaded), try item("big.bin", in: loaded)]
        #expect(items.filter { !$0.isRemembered }.isEmpty)
        let trashed = Trashed()
        let results = await trashed.cleaner().remove(items, method: .trash)
        #expect(results.map(\.error) == [nil, nil])
        #expect(trashed.paths == [fx.path("folder"), fx.path("big.bin")])
    }

    @Test(arguments: ["added", "edited", "deleted"])
    func aChangedFolderStays(_ kind: String) async throws {
        let fx = try Fixture()
        let snapshot = try await made(fx)
        let loaded = try reload(snapshot)
        try await change(kind, fx)
        let trashed = Trashed()
        // The mark survives a removal from the tree, and a second save.
        let other = try #require(loaded.node("big.bin")).id
        for tree in [loaded, loaded.removing(other), try reload(loaded)] {
            let item = try item("folder", in: tree)
            for method in [RemovalMethod.trash, .permanent] {
                let result = await trashed.cleaner().remove([item], method: method)[0]
                #expect(result.error == "Changed since the scan. Rescan and review it again.")
            }
        }
        #expect(trashed.paths.isEmpty && FileManager.default.fileExists(atPath: fx.path("folder/sub")))
        // A fresh scan's move to the Trash is as before.
        let fresh = await trashed.cleaner().remove([try item("folder", in: snapshot)], method: .trash)[0]
        #expect(fresh.error == nil && trashed.paths.count == 1)
    }

    @Test func devicesAreFoundByUUID() async throws {
        let fx = try Fixture()
        let snapshot = try await made(fx)
        let real = try #require(snapshot.identity(of: 0)).device
        let uuid = UUID()
        let saved = VolumeIdentifiers(uuid: { $0 == real ? uuid : nil }, device: { _ in nil })
        let data = archive(snapshot, saved)
        func load(_ device: Int32?) throws -> RememberedScan {
            try RememberedScan(data: data, volumes: VolumeIdentifiers(
                uuid: { _ in nil }, device: { $0 == uuid ? device : nil }))
        }
        let moved = try load(real + 1)
        #expect(moved.snapshot.identity(of: 0)?.device == real + 1 && !moved.rootIsUnchanged)
        try #expect(load(real).rootIsUnchanged)
        let unknown = try load(nil)
        #expect(!unknown.rootIsUnchanged && unknown.snapshot.identity(of: 0)?.device == -1)
        let trashed = Trashed()
        let result = await trashed.cleaner().remove([try item("folder", in: unknown.snapshot)], method: .trash)[0]
        #expect(result.error != nil && trashed.paths.isEmpty)
    }

    @Test func mountedVolumesHaveIdentifiers() throws {
        var info = stat()
        #expect(lstat(NSTemporaryDirectory(), &info) == 0)
        let volumes = VolumeIdentifiers.mounted()
        let uuid = try #require(volumes.uuid(info.st_dev))
        #expect(volumes.device(uuid) == info.st_dev)
    }
}
