import Foundation
import Synchronization
import Testing
@testable import DiskEngine

final class TrashLog: Sendable {
    private let store = Mutex<[String]>([])
    var paths: [String] { store.withLock { $0 } }
    func record(_ url: URL) { store.withLock { $0.append(url.path) } }
}

/// Collects the named folders, all of which must be inside the fixture.
private func collect(_ fx: Fixture, _ paths: [String]) async throws -> [CollectedItem] {
    let snap = try await fx.scan()
    var collection = DiskEngine.Collection()
    for path in paths {
        let id = try #require(snap.node(path)).id
        collection = try collection.adding(id, from: snap, scanComplete: true).get()
    }
    return collection.items
}

/// The only way these tests call the cleaner: every path is checked against the fixture first.
private func remove(_ fx: Fixture, _ items: [CollectedItem], _ method: RemovalMethod,
                    log: TrashLog) async throws -> [RemovalResult] {
    for item in items {
        try #require(item.path.utf8.starts(with: (fx.root + "/").utf8))
        try #require(!item.path.utf8.split(separator: UInt8(ascii: "/")).contains { $0.elementsEqual("..".utf8) })
    }
    let cleaner = Cleaner(trash: { log.record($0); return nil })
    return await cleaner.remove(items, method: method)
}

private func exists(_ path: String) -> Bool {
    var st = stat()
    return lstat(path, &st) == 0
}

private func names(_ path: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: path).sorted()
}

@Suite struct CleanerTests {
    @Test(arguments: [RemovalMethod.trash, .permanent])
    func replacedFoldersAreSkipped(method: RemovalMethod) async throws {
        let fx = try Fixture()
        try fx.file("swapped/x", size: 100)
        try fx.file("linked/x", size: 100)
        try fx.file("parent/child/x", size: 100)
        try fx.file("precious/keep", size: 100)
        let items = try await collect(fx, ["swapped", "linked", "parent/child"])
        #expect(rename(fx.path("swapped"), fx.path("old-swapped")) == 0)
        try fx.file("swapped/new", size: 100)
        #expect(rename(fx.path("linked"), fx.path("old-linked")) == 0)
        #expect(symlink(fx.path("precious"), fx.path("linked")) == 0)
        #expect(rename(fx.path("parent"), fx.path("moved")) == 0)
        #expect(symlink(fx.path("moved"), fx.path("parent")) == 0)

        let log = TrashLog()
        let results = try await remove(fx, items, method, log: log)
        #expect(results.count == 3)
        #expect(results.allSatisfy { $0.error != nil && !$0.isPartial })
        #expect(log.paths.isEmpty)
        #expect(exists(fx.path("swapped/new")))
        #expect(exists(fx.path("precious/keep")))
        #expect(exists(fx.path("moved/child/x")))
        #expect(try names(fx.root) == ["linked", "moved", "old-linked", "old-swapped", "parent", "precious", "swapped"])
    }

    @Test func oneFailureDoesNotStopTheRest() async throws {
        let fx = try Fixture()
        try fx.file("one/x")
        try fx.file("two/x")
        try fx.file("three/x")
        let items = try await collect(fx, ["one", "two", "three"])
        #expect(rmdirAll(fx, "two"))
        let log = TrashLog()
        let results = try await remove(fx, items, .trash, log: log)
        #expect(results.map { $0.error == nil } == [true, false, true])
        #expect(log.paths == [fx.path("one"), fx.path("three")])
    }

    @Test func trashErrorsAreReported() async throws {
        let fx = try Fixture()
        try fx.file("one/x")
        let items = try await collect(fx, ["one"])
        try #require(items.allSatisfy { $0.path.hasPrefix(fx.root + "/") })
        let results = await Cleaner(trash: { _ in throw CocoaError(.fileWriteNoPermission) })
            .remove(items, method: .trash)
        #expect(results.first?.error != nil)
        #expect(results.first?.isPartial == false)
    }

    @Test func permanentDeleteRemovesATreeAndOnlyTheLinkItself() async throws {
        let fx = try Fixture()
        try fx.file("doomed/deep/er/big.bin", size: 2_000_000)
        try fx.file("survivor/keep", size: 100)
        #expect(symlink(fx.path("survivor"), fx.path("doomed/deep/link")) == 0)
        try fx.file("single.bin", size: 1_500_000)
        let items = try await collect(fx, ["doomed", "single.bin"])
        let log = TrashLog()
        let results = try await remove(fx, items, .permanent, log: log)
        #expect(results.allSatisfy { $0.error == nil && !$0.isPartial })
        #expect(try names(fx.root) == ["survivor"])
        #expect(exists(fx.path("survivor/keep")))
        #expect(log.paths.isEmpty)
    }

    @Test func permanentDeleteReportsAPartialFailureAndKeepsTheName() async throws {
        let fx = try Fixture()
        for i in 0..<5 { try fx.file("doomed/free\(i)/x", size: 100) }
        try fx.file("doomed/locked/held", size: 100)
        let items = try await collect(fx, ["doomed"])
        #expect(chflags(fx.path("doomed/locked/held"), UInt32(UF_IMMUTABLE)) == 0)
        let log = TrashLog()
        let results = try await remove(fx, items, .permanent, log: log)
        #expect(results.first?.error != nil)
        #expect(results.first?.isPartial == true)
        #expect(try names(fx.root) == ["doomed"])
        #expect(exists(fx.path("doomed/locked/held")))
        #expect(log.paths.isEmpty)
    }

    @Test func permanentDeleteThatRemovesNothingIsNotPartial() async throws {
        let fx = try Fixture()
        try fx.file("locked.bin", size: 1_500_000)
        let items = try await collect(fx, ["locked.bin"])
        #expect(chflags(fx.path("locked.bin"), UInt32(UF_IMMUTABLE)) == 0)
        let results = try await remove(fx, items, .permanent, log: TrashLog())
        #expect(results.first?.error != nil)
        #expect(results.first?.isPartial == false)
        #expect(try names(fx.root) == ["locked.bin"])
    }

    @Test func oddPathsAreRejected() async throws {
        let fx = try Fixture()
        let identity = FileIdentity(device: 0, inode: 0)
        let items = ["", "relative", "/", fx.path("a/../b")].enumerated().map {
            CollectedItem(id: UInt32($0.offset), path: $0.element, bytes: 0, identity: identity, assessment: nil)
        }
        let log = TrashLog()
        // None of these may reach the trash closure, and only the trash method is used.
        let results = await Cleaner(trash: { log.record($0); return nil }).remove(items, method: .trash)
        #expect(results.allSatisfy { $0.error != nil })
        #expect(log.paths.isEmpty)
    }

    @Test(arguments: [RemovalMethod.trash, .permanent])
    func newRepositoriesAndUnreadableFoldersRefuseRemoval(method: RemovalMethod) async throws {
        let fx = try Fixture()
        for name in ["checkout", "bare", "locked"] { try fx.file("\(name)/sub/x", size: 100) }
        let items = try await collect(fx, ["checkout", "bare", "locked"])
        try fx.folder("checkout/sub/.git")
        for part in ["HEAD", "refs/r", "objects/o"] { try fx.file("bare/sub/\(part)") }
        #expect(chmod(fx.path("locked/sub"), 0) == 0)
        let log = TrashLog()
        let results = try await remove(fx, items, method, log: log)
        #expect(results.allSatisfy { $0.error != nil && !$0.isPartial })
        #expect(log.paths.isEmpty)
        #expect(try names(fx.root) == ["bare", "checkout", "locked"])
    }

    @Test func permanentDeleteRefusesChangedContents() async throws {
        let fx = try Fixture()
        let cases = ["added", "removedFile", "newFolder", "grown", "edited", "swapped"]
        for name in cases {
            try fx.file("\(name)/sub/x", size: 100)
            try fx.file("\(name)/sub/y", size: 100)
        }
        try fx.file("single.bin", size: 1_500_000)
        let items = try await collect(fx, cases + ["single.bin"])
        try fx.file("added/sub/z", size: 0)
        #expect(unlink(fx.path("removedFile/sub/y")) == 0)
        try fx.folder("newFolder/sub/empty")
        try fx.file("grown/sub/x", size: 200_000)
        for path in ["edited/sub/x", "single.bin"] {
            let handle = try #require(FileHandle(forWritingAtPath: fx.path(path)))
            try handle.write(contentsOf: Data([1]))
            try handle.close()
        }
        // Same counts and sizes, but the folder itself changed.
        #expect(rename(fx.path("swapped/sub/x"), fx.path("swapped/sub/w")) == 0)
        let log = TrashLog()
        let results = try await remove(fx, items, .permanent, log: log)
        for result in results {
            #expect(result.error?.hasPrefix("Changed since the scan") == true, "\(result.item.path)")
            #expect(!result.isPartial)
        }
        #expect(try names(fx.root) == (cases + ["single.bin"]).sorted())
        // The trash keeps whatever is there now.
        let trashed = try await remove(fx, items, .trash, log: log)
        #expect(trashed.allSatisfy { $0.error == nil })
    }

    @Test func unchangedFoldersWithLinksAndClonesCanBeDeleted() async throws {
        let fx = try Fixture()
        let big = try fx.file("outside/big.bin", size: 3_000_000)
        let small = try fx.file("outside/small.bin", size: 400_000)
        try fx.folder("doomed/inner")
        #expect(link(big, fx.path("doomed/big-link")) == 0)
        #expect(link(small, fx.path("doomed/inner/small-link")) == 0)
        #expect(clonefile(big, fx.path("doomed/clone"), 0) == 0)
        let own = try fx.file("doomed/own.bin", size: 2_000_000)
        #expect(link(own, fx.path("doomed/inner/own-again")) == 0)
        #expect(symlink(fx.path("outside"), fx.path("doomed/inner/link")) == 0)
        try fx.file("doomed/future", size: 100)
        var times = [timeval](repeating: timeval(tv_sec: time(nil) + 100_000, tv_usec: 0), count: 2)
        #expect(utimes(fx.path("doomed/future"), &times) == 0)
        let items = try await collect(fx, ["doomed"])
        let results = try await remove(fx, items, .permanent, log: TrashLog())
        #expect(results.first?.error == nil)
        #expect(try names(fx.root) == ["outside"])
    }

    @Test func itemsWithoutScanDetailsAreNotDeletedForGood() async throws {
        let fx = try Fixture()
        try fx.file("one/x")
        let scanned = try #require(try await collect(fx, ["one"]).first)
        let bare = CollectedItem(id: scanned.id, path: scanned.path, bytes: scanned.bytes,
                                 identity: scanned.identity, assessment: nil)
        let results = try await remove(fx, [bare], .permanent, log: TrashLog())
        #expect(results.first?.error != nil)
        #expect(try names(fx.root) == ["one"])
    }

    @Test func linkedParentsAreSeenBehindCombiningNames() async throws {
        let fx = try Fixture()
        try fx.file("top/\u{301}mid/leaf/x", size: 100)
        let items = try await collect(fx, ["top/\u{301}mid/leaf"])
        #expect(rename(fx.path("top/\u{301}mid"), fx.path("top/real")) == 0)
        #expect(symlink(fx.path("top/real"), fx.path("top/\u{301}mid")) == 0)
        let log = TrashLog()
        let cleaner = Cleaner(trash: { log.record($0); return nil })
        #expect(items.allSatisfy { $0.path.utf8.starts(with: (fx.root + "/").utf8) })
        let results = await cleaner.remove(items, method: .trash)
        #expect(results.first?.error != nil)
        #expect(log.paths.isEmpty)
    }

    /// Removes a small folder that the test made, so that it is missing at removal time.
    private func rmdirAll(_ fx: Fixture, _ name: String) -> Bool {
        unlink(fx.path(name + "/x")) == 0 && rmdir(fx.path(name)) == 0
    }
}
