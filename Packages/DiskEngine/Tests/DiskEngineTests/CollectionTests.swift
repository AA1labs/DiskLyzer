import Foundation
import Testing
@testable import DiskEngine

@Suite struct CollectionTests {
    private func snapshot(_ fx: Fixture) async throws -> DiskSnapshot {
        try fx.file("a/b/big.bin", size: 2_000_000)
        try fx.file("other/x", size: 100)
        try fx.file("repo/.git/config")
        try fx.file("holder/repo/.git/config")
        try fx.file(".Trash/old/x")
        try fx.file("partial/locked/x")
        #expect(chmod(fx.path("partial/locked"), 0) == 0)
        return try await fx.scan()
    }

    @Test func refusals() async throws {
        let fx = try Fixture()
        let snap = try await snapshot(fx)
        func refusal(_ path: String, complete: Bool = true) throws -> CollectRefusal? {
            let id = try #require(snap.node(path)).id
            guard case .failure(let error) = DiskEngine.Collection().adding(id, from: snap, scanComplete: complete)
            else { return nil }
            #expect(error.errorDescription?.isEmpty == false)
            return error
        }
        #expect(try refusal("") == .scanRoot)
        #expect(try refusal("repo") == .protected)
        #expect(try refusal("holder") == .protected)
        #expect(try refusal("partial") == .incomplete)
        #expect(try refusal(".Trash") == .trashFolder)
        #expect(try refusal(".Trash/old") == .trashFolder)
        #expect(try refusal("a", complete: false) == .scanInProgress)
        #expect(try refusal("a") == nil)
        guard case .failure(.unrepresentablePath) = DiskEngine.Collection().adding(9999, from: snap, scanComplete: true)
        else { Issue.record("unknown node was accepted"); return }
    }

    @Test func parentsAbsorbChildren() async throws {
        let fx = try Fixture()
        let snap = try await snapshot(fx)
        let a = try #require(snap.node("a"))
        let b = try #require(snap.node("a/b"))
        let other = try #require(snap.node("other"))
        let child = try DiskEngine.Collection().adding(b.id, from: snap, scanComplete: true).get()
            .adding(other.id, from: snap, scanComplete: true).get()
        #expect(child.totalBytes == b.bytes + other.bytes)
        let parent = try child.adding(a.id, from: snap, scanComplete: true).get()
        #expect(parent.items.map(\.id) == [other.id, a.id])
        #expect(child.items.count == 2)
        let again = try parent.adding(b.id, from: snap, scanComplete: true).get()
        #expect(again.items == parent.items)
        #expect(try parent.adding(a.id, from: snap, scanComplete: true).get().items == parent.items)
        #expect(parent.removing(a.id).items.map(\.id) == [other.id])
        let item = try #require(parent.items.last)
        #expect(item.path == fx.path("a"))
        #expect(item.identity == snap.identity(of: a.id))
    }

    @Test func combiningCharactersDoNotHideContainment() async throws {
        let fx = try Fixture()
        try fx.file("a/\u{301}b/x")
        let snap = try await fx.scan()
        let a = try #require(snap.node("a"))
        let child = try #require(snap.node("a/\u{301}b"))
        let parentFirst = try DiskEngine.Collection().adding(a.id, from: snap, scanComplete: true).get()
            .adding(child.id, from: snap, scanComplete: true).get()
        #expect(parentFirst.items.map(\.id) == [a.id])
        let childFirst = try DiskEngine.Collection().adding(child.id, from: snap, scanComplete: true).get()
            .adding(a.id, from: snap, scanComplete: true).get()
        #expect(childFirst.items.map(\.id) == [a.id])
    }
}
