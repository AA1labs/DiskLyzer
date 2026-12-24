import Foundation
import Testing
@testable import DiskEngine

/// A trash folder inside the fixture, on the same volume as what goes into it.
private func fakeTrash(_ fx: Fixture) throws -> Cleaner {
    let bin = try fx.folder("fake-trash")
    return Cleaner(trash: { url in
        let kept = URL(fileURLWithPath: bin).appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: kept)
        return kept
    })
}

private func trashed(_ fx: Fixture, _ path: String) async throws -> (Cleaner, CollectedItem, URL) {
    let snap = try await fx.scan()
    let id = try #require(snap.node(path)).id
    let item = try #require(try DiskEngine.Collection().adding(id, from: snap, scanComplete: true).get().items.first)
    try #require(item.path.hasPrefix(fx.root + "/"))
    let cleaner = try fakeTrash(fx)
    let result = try #require(await cleaner.remove([item], method: .trash).first)
    #expect(result.error == nil)
    return (cleaner, item, try #require(result.trashed))
}

private func text(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

private func refusal(_ cleaner: Cleaner, _ item: CollectedItem, _ url: URL) async -> RestoreError? {
    do {
        try await cleaner.restore(item, from: url)
        return nil
    } catch {
        return error as? RestoreError
    }
}

@Suite struct RestoreTests {
    @Test func putsTheSameItemBack() async throws {
        let fx = try Fixture()
        try fx.write("parent/doomed/note", "mine")
        let (cleaner, item, url) = try await trashed(fx, "parent/doomed")
        #expect(text(fx.path("parent/doomed/note")) == nil)
        try await cleaner.restore(item, from: url)
        #expect(text(fx.path("parent/doomed/note")) == "mine")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func neverOverwritesATakenName() async throws {
        let fx = try Fixture()
        try fx.write("doomed/note", "old")
        let (cleaner, item, url) = try await trashed(fx, "doomed")
        // An empty folder is the case a plain rename would silently replace.
        try fx.folder("doomed")
        #expect(await refusal(cleaner, item, url) == .nameTaken)
        try fx.write("doomed/note", "new")
        #expect(await refusal(cleaner, item, url) == .nameTaken)
        #expect(text(fx.path("doomed/note")) == "new")
        #expect(text(url.path + "/note") == "old")
    }

    @Test func refusesAnEmptiedOrReplacedTrashItem() async throws {
        let fx = try Fixture()
        try fx.write("doomed/note", "old")
        let (cleaner, item, url) = try await trashed(fx, "doomed")
        try FileManager.default.moveItem(atPath: url.path, toPath: fx.path("aside"))
        #expect(await refusal(cleaner, item, url) == .emptied)
        try fx.write("aside-link-target/x", "x")
        #expect(symlink(fx.path("aside"), url.path) == 0)
        #expect(await refusal(cleaner, item, url) == .replaced)
        #expect(unlink(url.path) == 0)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(await refusal(cleaner, item, url) == .replaced)
        #expect(text(fx.path("doomed/note")) == nil)
        #expect(text(fx.path("aside/note")) == "old")
    }

    @Test func refusesAMissingOrLinkedParent() async throws {
        let fx = try Fixture()
        try fx.write("parent/doomed/note", "old")
        let (cleaner, item, url) = try await trashed(fx, "parent/doomed")
        #expect(rename(fx.path("parent"), fx.path("moved")) == 0)
        #expect(await refusal(cleaner, item, url) == .parentMissing)
        #expect(symlink(fx.path("moved"), fx.path("parent")) == 0)
        #expect(await refusal(cleaner, item, url) == .parentIsLink)
        #expect(text(url.path + "/note") == "old")
        #expect(text(fx.path("moved/doomed/note")) == nil)
    }

    @Test func saysWhatToDoWithoutPermission() async throws {
        let fx = try Fixture()
        try fx.write("parent/doomed/note", "old")
        let (cleaner, item, url) = try await trashed(fx, "parent/doomed")
        #expect(chmod(fx.path("parent"), 0o555) == 0)
        #expect(await refusal(cleaner, item, url) == .noPermission)
        let message = RestoreError.noPermission.errorDescription ?? ""
        #expect(message.contains("Full Disk Access") && message.contains("Put Back"))
        #expect(text(url.path + "/note") == "old")
        #expect(chmod(fx.path("parent"), 0o755) == 0)
    }
}
