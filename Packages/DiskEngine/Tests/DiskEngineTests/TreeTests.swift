import Foundation
import Testing
@testable import DiskEngine

@Suite struct TreeTests {
    @Test func removingLowersAncestorsAndKeepsTheOriginal() async throws {
        let fx = try Fixture()
        try fx.file("a/b/big.bin", size: 2_000_000)
        try fx.file("a/b/deeper/x", size: 100)
        try fx.file("a/keep", size: 100)
        let snap = try await fx.scan()
        let a = try #require(snap.node("a"))
        let b = try #require(snap.node("a/b"))
        let after = snap.removing(b.id)
        #expect(after.info(b.id) == nil)
        #expect(after.node("a/b/deeper") == nil)
        #expect(after.info(try #require(snap.node("a/b/deeper")).id) == nil)
        #expect(after.info(0)?.bytes == snap.info(0)!.bytes - b.bytes)
        #expect(after.info(a.id)?.bytes == a.bytes - b.bytes)
        #expect(after.info(a.id)?.fileCount == 1)
        #expect(after.info(a.id)?.folderCount == 0)
        #expect(snap.info(a.id)?.bytes == a.bytes)
        #expect(snap.node("a/b/big.bin") != nil)
        #expect(after.removing(0).info(0) != nil)

        let file = try #require(snap.node("a/b/big.bin"))
        #expect(snap.removing(file.id).info(b.id)?.fileCount == 1)
    }

    @Test func removingSeveralAtOnceMatchesOneByOne() async throws {
        let fx = try Fixture()
        try fx.file("a/b/big.bin", size: 2_000_000)
        try fx.file("a/c/x", size: 100)
        try fx.file("d/y", size: 100)
        let snap = try await fx.scan()
        let ids = try ["a/b/big.bin", "a", "a/c", "d"].map { try #require(snap.node($0)).id }
        for order in [ids, ids.reversed(), ids + ids + [0, 999]] {
            let after = snap.removing(order)
            #expect(after.info(0)?.bytes == 0)
            #expect(after.info(0)?.fileCount == 0)
            #expect(after.info(0)?.folderCount == 0)
            #expect(after.children(of: 0).isEmpty)
            #expect(ids.allSatisfy { after.info($0) == nil })
        }
        #expect(snap.info(0)?.fileCount == 3)
    }

    @Test func pathsWithInvalidUTF8AreNotRepresentable() {
        var builder = TreeBuilder(rootPath: "/tmp/x", protected: .none)
        var listing = Listing()
        listing.addKid(name: [0x61, 0xFF, 0x62], isFolder: true)
        listing.addKid(name: Array("ok".utf8), isFolder: true)
        let ids = builder.add(listing, to: 0)
        let snap = builder.snapshot()
        #expect(snap.path(of: ids[0]) == nil)
        #expect(snap.path(of: ids[1]) == "/tmp/x/ok")
        #expect(snap.info(ids[0])?.name == "a\u{FFFD}b")
        #expect(snap.info(999) == nil)
        #expect(snap.children(of: 999).isEmpty)
        #expect(snap.path(of: 999) == nil)
        #expect(snap.identity(of: 999) == nil)
        #expect(snap.ancestors(of: 999).isEmpty)
        #expect(!snap.containsProtected(999))
        #expect(snap.looseBytes(of: 999) == 0)
    }
}

@Suite struct ChildLookupTests {
    @Test func findsAChildByItsExactBytesOnly() async throws {
        let fx = try Fixture()
        try fx.file("caf\u{E9}/inner/x", size: 100)
        try fx.file("Docs/y", size: 100)
        let snap = try await fx.scan()
        let cafe = try #require(snap.children(of: 0).first { $0.name != "Docs" })
        #expect(snap.child(of: 0, named: cafe.name) == cafe.id)
        #expect(snap.child(of: cafe.id, named: "inner") == snap.node(cafe.name + "/inner")?.id)
        // The other Unicode spelling compares equal as a String but is a different name.
        let other = cafe.name.utf8.count == "caf\u{E9}".utf8.count ? "cafe\u{301}" : "caf\u{E9}"
        #expect(snap.child(of: 0, named: other) == nil)
        #expect(snap.child(of: 0, named: "docs") == nil)
        #expect(snap.child(of: 0, named: "Docs/y") == nil)
        #expect(snap.child(of: 9999, named: "Docs") == nil)
        #expect(snap.removing(cafe.id).child(of: 0, named: cafe.name) == nil)
    }
}
