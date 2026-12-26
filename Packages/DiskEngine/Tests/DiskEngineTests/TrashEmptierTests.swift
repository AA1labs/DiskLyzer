import Foundation
import Synchronization
import Testing
@testable import DiskEngine

/// A made-up Trash inside a temporary folder. The real one is never touched.
private struct Bin {
    let fx: Fixture
    let emptier: TrashEmptier

    init() throws {
        fx = try Fixture()
        try fx.folder("Trash")
        emptier = TrashEmptier(folder: fx.path("Trash"))
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(fx.path(path), &info) == 0
    }
}

private final class Log: Sendable {
    private let store = Mutex<[TrashProgress]>([])
    var all: [TrashProgress] { store.withLock { $0 } }
    var add: @Sendable (TrashProgress) -> Void { { [self] one in store.withLock { $0.append(one) } } }
}

@Suite struct TrashEmptierTests {
    @Test func theContentsGoAndTheFolderStays() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/old.dmg", size: 9000)
        try bin.fx.file("Trash/folder/a/b", size: 5000)
        try bin.fx.file("Trash/.hidden", size: 10)
        let found = try await bin.emptier.look()
        #expect(Set(found.entries.map(\.name)) == ["old.dmg", "folder", ".hidden"])
        #expect(found.entries.first?.name == "old.dmg" && found.bytes >= 14_000)
        let log = Log()
        let report = await bin.emptier.empty(found, progress: log.add)
        #expect(report.removed == 3 && report.kept.isEmpty && report.arrived == 0 && !report.stopped)
        #expect(report.freedBytes == found.bytes)
        #expect(log.all.last == TrashProgress(done: 3, total: 3, freedBytes: found.bytes))
        let left = try FileManager.default.contentsOfDirectory(atPath: bin.fx.path("Trash"))
        #expect(bin.exists("Trash") && left.isEmpty)
    }

    @Test func linksGoButNeverWhatTheyPointAt() async throws {
        let bin = try Bin()
        try bin.fx.file("precious/keep", size: 100)
        try bin.fx.folder("Trash/folder")
        #expect(symlink(bin.fx.path("precious"), bin.fx.path("Trash/top")) == 0)
        #expect(symlink(bin.fx.path("precious/keep"), bin.fx.path("Trash/folder/inner")) == 0)
        let report = await bin.emptier.empty(try await bin.emptier.look())
        #expect(report.removed == 2 && report.kept.isEmpty)
        #expect(bin.exists("precious/keep") && !bin.exists("Trash/top") && !bin.exists("Trash/folder"))
    }

    @Test func whatArrivedOrChangedAfterLookingStays() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/listed", size: 100)
        try bin.fx.file("Trash/swapped", size: 100)
        let found = try await bin.emptier.look()
        try bin.fx.file("Trash/late", size: 100)
        #expect(rename(bin.fx.path("Trash/swapped"), bin.fx.path("swapped-before")) == 0)
        try bin.fx.file("Trash/swapped", size: 200)
        let report = await bin.emptier.empty(found)
        #expect(report.removed == 1 && report.arrived == 1)
        #expect(report.kept.map(\.name) == ["swapped"])
        #expect(bin.exists("Trash/late") && bin.exists("Trash/swapped") && !bin.exists("Trash/listed"))
    }

    @Test func onlyAnItemKeptForPermissionIsMarkedAsSuch() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/shut/inside", size: 100)
        try bin.fx.file("Trash/locked", size: 100)
        #expect(chflags(bin.fx.path("Trash/locked"), UInt32(UF_IMMUTABLE)) == 0)
        chmod(bin.fx.path("Trash/shut"), 0o500)
        defer {
            chmod(bin.fx.path("Trash/shut"), 0o755)
            chflags(bin.fx.path("Trash/locked"), 0)
        }
        let report = await bin.emptier.empty(try await bin.emptier.look())
        #expect(report.kept.first { $0.name == "shut" }?.noPermission == true)
        #expect(report.kept.first { $0.name == "locked" }?.noPermission == false)
    }

    @Test func aLockedItemStaysWithAReasonAndTheRestGo() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/locked", size: 100)
        try bin.fx.file("Trash/other", size: 100)
        #expect(chflags(bin.fx.path("Trash/locked"), UInt32(UF_IMMUTABLE)) == 0)
        let report = await bin.emptier.empty(try await bin.emptier.look())
        #expect(report.removed == 1 && report.kept.map(\.name) == ["locked"])
        #expect(report.kept.first?.reason == "It is locked. Unlock it in Finder first.")
        var info = stat()
        #expect(lstat(bin.fx.path("Trash/locked"), &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0)
        chflags(bin.fx.path("Trash/locked"), 0)
    }

    @Test func aTrashThatIsALinkIsRefused() async throws {
        let fx = try Fixture()
        try fx.file("elsewhere/keep", size: 100)
        #expect(symlink(fx.path("elsewhere"), fx.path("Trash")) == 0)
        let emptier = TrashEmptier(folder: fx.path("Trash"))
        await #expect(throws: TrashLookError.notAFolder) { try await emptier.look() }
    }

    @Test func anUnreadableTrashIsSaidAndNotShownAsEmpty() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/x", size: 100)
        chmod(bin.fx.path("Trash"), 0o000)
        defer { chmod(bin.fx.path("Trash"), 0o755) }
        await #expect(throws: TrashLookError.unreadable) { try await bin.emptier.look() }
    }

    @Test func noTrashFolderIsAnEmptyTrash() async throws {
        let fx = try Fixture()
        let found = try await TrashEmptier(folder: fx.path("none")).look()
        #expect(found.entries.isEmpty)
    }

    @Test func stopTakesEffectBetweenItems() async throws {
        let bin = try Bin()
        for name in ["a", "b", "c"] { try bin.fx.file("Trash/\(name)", size: 100) }
        let done = Mutex(false)
        let report = await bin.emptier.empty(
            try await bin.emptier.look(), shouldStop: { done.withLock { $0 } },
            progress: { if $0.done == 1 { done.withLock { $0 = true } } })
        #expect(report.stopped && report.removed == 1 && report.arrived == 0)
        let left = try FileManager.default.contentsOfDirectory(atPath: bin.fx.path("Trash"))
        #expect(left.count == 2)
    }

    @Test func aRepositoryInTheTrashGoesButStaysRefusedElsewhere() async throws {
        let bin = try Bin()
        try bin.fx.file("Trash/project/.git/HEAD", size: 40)
        try bin.fx.file("project/.git/HEAD", size: 40)
        var info = stat()
        #expect(lstat(bin.fx.path("project"), &info) == 0)
        let item = CollectedItem(id: 0, path: bin.fx.path("project"), bytes: 40, identity: identity(of: info),
                                 assessment: nil)
        let refused = await Cleaner(trash: { _ in nil }).remove([item], method: .trash)
        #expect(refused.first?.error?.contains("Git") == true && bin.exists("project"))
        let report = await bin.emptier.empty(try await bin.emptier.look())
        #expect(report.removed == 1 && !bin.exists("Trash/project"))
    }
}
