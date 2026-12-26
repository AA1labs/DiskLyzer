import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private let mb = 1_000_000

private func tree(_ fx: Fixture) throws {
    try fx.file("app/package.json", size: 100)
    try fx.file("app/node_modules/lib/big.bin", size: 2 * mb)
    try fx.file("media/deep/er/movie.bin", size: 3 * mb)
    try fx.file("media/deep/small", size: 10)
    try fx.file("repo/.git/HEAD", size: 10)
    try fx.file("repo/data", size: mb + 500_000)
    try fx.file("other/a/b/c", size: 4000)
}

private func listed(_ old: DiskSnapshot, _ changes: ScanChanges) async throws -> (DiskSnapshot, [String]) {
    let seen = Mutex<[String]>([])
    var scanner = rescanner()
    scanner.hooks.willList = { path in seen.withLock { $0.append(path) } }
    let result = try await rescan(old, changes, with: scanner)
    return (result, seen.withLock { $0.sorted() })
}

@Suite struct RescanTests {
    @Test func unchangedFoldersAreNotListedAgain() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        let (same, first) = try await listed(old, changes(fx, []))
        #expect(first == [fx.root])
        #expect(same.isFastRescan && same.uncertainBytes == 0)
        try await expectEqualsFull(same, fx)
        try fx.file("media/deep/new.bin", size: 2 * mb)
        let (next, second) = try await listed(same, changes(fx, ["media/deep"]))
        #expect(second == [fx.root, fx.path("media/deep")])
        try await expectEqualsFull(next, fx)
    }

    /// What changes after the list was made must still be news after a relaunch.
    @Test func theNextWatchBeginsWhereTheChangesEnd() async throws {
        let fx = try Fixture()
        try fx.file("a/data", size: 10)
        let old = try await fx.scan()
        let through = try #require(old.eventID) + 1
        var changes = ScanChanges(folders: [fx.path("a")])
        changes.through = through
        let fast = try await rescan(old, changes)
        #expect(fast.isFastRescan && fast.eventID == through)
        // Everything is read after this point, so the list no longer matters.
        let later = ChangeWatcher.currentEventID()
        changes.subtrees = [Array(fast.rootPath.utf8)]
        let full = try await rescan(old, changes)
        #expect(!full.isFastRescan && full.eventID.map { $0 >= later } == true)
    }

    @Test func aRenameAndBackRereadsTheFolder() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        try FileManager.default.moveItem(atPath: fx.path("media/deep"), toPath: fx.path("media/away"))
        try fx.file("media/away/er/more.bin", size: 2 * mb)
        try FileManager.default.moveItem(atPath: fx.path("media/away"), toPath: fx.path("media/deep"))
        let result = try await rescan(old, changes(fx, ["media", "media/away/er"]))
        try await expectEqualsFull(result, fx)
    }

    @Test func aMoveOutAndBackRereadsTheFolder() async throws {
        let fx = try Fixture()
        try tree(fx)
        try fx.folder("elsewhere")
        let old = try await fx.scan()
        try FileManager.default.moveItem(atPath: fx.path("media/deep"), toPath: fx.path("elsewhere/deep"))
        try fx.file("elsewhere/deep/er/more.bin", size: 2 * mb)
        try FileManager.default.moveItem(atPath: fx.path("elsewhere/deep"), toPath: fx.path("media/deep"))
        let result = try await rescan(old, changes(fx, ["media", "elsewhere", "elsewhere/deep/er"]))
        try await expectEqualsFull(result, fx)
    }

    @Test func aFolderWithoutSearchPermissionIsReread() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        #expect(chmod(fx.path("other"), 0o600) == 0)
        let result = try await rescan(old, changes(fx, [""]))
        try await expectEqualsFull(result, fx)
        #expect(chmod(fx.path("other"), 0o755) == 0)
        try await expectEqualsFull(try await rescan(result, changes(fx, [""])), fx)
    }

    @Test func aBigFileHeldOpenIsFoundByLookingAtIt() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        let file = try #require(FileHandle(forWritingAtPath: fx.path("media/deep/er/movie.bin")))
        try file.seekToEnd()
        try file.write(contentsOf: Data(count: 2 * mb))
        try file.synchronize()
        let result = try await rescan(old, changes(fx, []))
        try await expectEqualsFull(result, fx)
        try file.close()
    }

    /// Accepted gap: a small file that stays open sends no event.
    @Test func gapSmallOpenFile() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        let file = try #require(FileHandle(forWritingAtPath: fx.path("media/deep/small")))
        try file.seekToEnd()
        try file.write(contentsOf: Data(count: 200_000))
        try file.synchronize()
        let open = try await rescan(old, changes(fx, []))
        let full = try await fx.scan()
        let difference = try #require(full.info(0)?.bytes) - (try #require(open.info(0)?.bytes))
        #expect(difference > 0 && difference < UInt64(mb))
        // Removal refuses what changed in the gap.
        let folder = try #require(open.node("media/deep"))
        let item = try #require(try Collection().adding(folder.id, from: open, scanComplete: true).get().items.first)
        #expect(throws: RemovalFailure.self) { try ContentsCheck.unchanged(item, at: item.path) }
        try file.close()
        // The close is reported.
        try await expectEqualsFull(try await rescan(open, changes(fx, ["media/deep"])), fx)
    }

    /// Accepted gap: the other name of a new small hard link is not searched for.
    @Test func gapSmallHardLink() async throws {
        let fx = try Fixture()
        try fx.file("one/data", size: 40_000)
        try fx.folder("two")
        let old = try await fx.scan()
        try FileManager.default.linkItem(atPath: fx.path("one/data"), toPath: fx.path("two/data"))
        let result = try await rescan(old, changes(fx, ["two"]))
        let full = try await fx.scan()
        let difference = try #require(result.info(0)?.bytes) - (try #require(full.info(0)?.bytes))
        #expect(result.uncertainBytes >= difference && difference > 0 && result.isFastRescan)
        // Carried over, and corrected once the source folder is reread.
        let again = try await rescan(result, changes(fx, []))
        #expect(again.uncertainBytes == result.uncertainBytes)
        let after = try await rescan(again, changes(fx, ["one"]))
        #expect(after.info(0)?.bytes == full.info(0)?.bytes)
        // A full scan starts again from nothing.
        #expect(try await fx.scan().uncertainBytes == 0)
    }

    @Test func gapSmallClonedFolder() async throws {
        let fx = try Fixture()
        try fx.file("source/inner/data", size: 40_000)
        try fx.folder("copies")
        let old = try await fx.scan()
        #expect(clonefile(fx.path("source"), fx.path("copies/source"), 0) == 0)
        let result = try await rescan(old, changes(fx, ["copies"]))
        let full = try await fx.scan()
        let difference = try #require(result.info(0)?.bytes) - (try #require(full.info(0)?.bytes))
        #expect(difference > 0 && result.uncertainBytes >= difference)
        #expect(try await rescan(result, changes(fx, ["source/inner"])).info(0)?.bytes == full.info(0)?.bytes)
    }

    @Test func tooMuchUncertainMeansAFullScan() async throws {
        let fx = try Fixture()
        try fx.file("one/data", size: 40_000)
        try fx.folder("two")
        let old = try await fx.scan()
        try FileManager.default.linkItem(atPath: fx.path("one/data"), toPath: fx.path("two/data"))
        let result = try await rescan(old, changes(fx, ["two"]), with: rescanner(uncertain: 1000))
        #expect(!result.isFastRescan && result.uncertainBytes == 0)
        try await expectEqualsFull(result, fx)
    }

    @Test func bigSharedFilesFindTheirPartner() async throws {
        let fx = try Fixture()
        try fx.file("linked/a/data", size: 2 * mb)
        try fx.file("cloned/a/inner/data", size: 3 * mb)
        try fx.folder("copies")
        let old = try await fx.scan()
        try FileManager.default.linkItem(atPath: fx.path("linked/a/data"), toPath: fx.path("copies/link"))
        #expect(clonefile(fx.path("cloned/a"), fx.path("copies/a"), 0) == 0)
        let result = try await rescan(old, changes(fx, ["copies"]))
        #expect(result.isFastRescan && result.uncertainBytes == 0)
        try await expectEqualsFull(result, fx)
        // One name goes, then the other changes.
        try FileManager.default.removeItem(atPath: fx.path("copies/link"))
        try FileManager.default.removeItem(atPath: fx.path("copies/a"))
        let after = try await rescan(result, changes(fx, ["copies"]))
        try await expectEqualsFull(after, fx)
    }

    @Test func removedItemsAreReadAgain() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        let gone = try #require(old.node("media/deep/er"))
        let result = try await rescan(old.removing(gone.id), changes(fx, []))
        try await expectEqualsFull(result, fx)
    }

    @Test func refusals() async throws {
        let fx = try Fixture()
        try tree(fx)
        let old = try await fx.scan()
        func fast(_ old: DiskSnapshot, _ scanner: DiskScanner = rescanner(),
                  _ change: ScanChanges? = nil) async throws -> Bool {
            let result = try await rescan(old, change ?? changes(fx, []), with: scanner)
            try await expectEqualsFull(result, fx)
            return result.isFastRescan
        }
        #expect(try await fast(old))
        var bare = old
        bare.recipe = nil
        #expect(try await !fast(bare))
        var other = rescanner()
        other.environment.build = "another"
        #expect(try await !fast(old, other))
        other = rescanner()
        other.environment.volumeEvents = { _ in UUID() }
        #expect(try await !fast(old, other))
        other = rescanner()
        other.environment.now = { Date.now.addingTimeInterval(8 * 86400) }
        #expect(try await !fast(old, other))
        let many = changes(fx, ["app", "media", "repo", "other", "other/a", "media/deep"])
        #expect(try await !fast(old, rescanner(limit: 1.0 / 3), many))
        var foreign = old
        foreign.nodes[1].device = 12345
        #expect(try await !fast(foreign))
        #expect(try await !fast(old, rescanner(), changes(fx, [], subtrees: [""])))
        var moved = old
        moved.nodes[0].inode += 1
        #expect(try await !fast(moved))
    }

    @Test func removalRefusesWhatIsNewerThanTheScan() async throws {
        let fx = try Fixture()
        try fx.file("folder/a", size: 100)
        let past = Date.now.addingTimeInterval(-1000)
        for name in ["folder/a", "folder"] {
            try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: fx.path(name))
        }
        let old = try await fx.scan()
        let folder = try #require(old.node("folder"))
        let item = try #require(try Collection().adding(folder.id, from: old, scanComplete: true).get().items.first)
        try ContentsCheck.unchanged(item, at: item.path)
        // Older than the scan, yet newer than what it saw, as after a rescan from memory.
        try FileManager.default.setAttributes(
            [.modificationDate: past.addingTimeInterval(500)], ofItemAtPath: fx.path("folder/a"))
        #expect(throws: RemovalFailure.self) { try ContentsCheck.unchanged(item, at: item.path) }
    }
}
