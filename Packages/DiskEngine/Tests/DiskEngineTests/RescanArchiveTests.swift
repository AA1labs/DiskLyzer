import CryptoKit
import Foundation
import Testing
@testable import DiskEngine

private func signed(_ body: Data) -> Data { body + Data(SHA256.hash(data: body)) }

private func tree(_ fx: Fixture) async throws -> DiskSnapshot {
    try fx.file("a/big", size: 2_000_000)
    try fx.file("a/small", size: 100)
    try fx.file("a/clone-source", size: 40_000)
    #expect(clonefile(fx.path("a/clone-source"), fx.path("a/clone"), 0) == 0)
    try FileManager.default.linkItem(atPath: fx.path("a/big"), toPath: fx.path("big-link"))
    try fx.file("b/c/d", size: 10)
    return try await fx.scan()
}

@Suite struct RescanArchiveTests {
    @Test func aLoadedScanRescansFromMemory() async throws {
        let fx = try Fixture()
        var snapshot = try await tree(fx)
        snapshot.recipe?.uncertain = 1234
        let loaded = try reload(snapshot)
        #expect(loaded.recipe == snapshot.recipe)
        #expect(loaded.eventID == snapshot.eventID && loaded.uncertainBytes == 1234)
        try fx.file("b/c/new", size: 1_500_000)
        let result = try await rescan(loaded, changes(fx, ["b/c"]))
        #expect(result.isFastRescan && !result.isRemembered)
        try await expectEqualsFull(result, fx)
    }

    @Test func removedNodesLeaveTheRecipe() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        let gone = try #require(snapshot.node("b/c"))
        let loaded = try reload(snapshot.removing(gone.id))
        #expect(loaded.recipe?.nodes.count == loaded.nodes.count)
        try await expectEqualsFull(try await rescan(loaded, changes(fx, [])), fx)
    }

    @Test func theFirstVersionStillOpens() async throws {
        let fx = try Fixture()
        let snapshot = try await tree(fx)
        let data = RememberedScan(snapshot: snapshot, finished: .now, volume: nil).data(version: 1)
        let loaded = try RememberedScan(data: data).snapshot
        #expect(loaded.recipe == nil && outline(loaded) == outline(snapshot))
        let result = try await rescan(loaded, changes(fx, []))
        #expect(!result.isFastRescan && result.recipe != nil)
    }

    @Test func damagedRecipesNeverCrash() async throws {
        let fx = try Fixture()
        let data = archive(try await tree(fx))
        for length in stride(from: 40, to: data.count - 32, by: 11) {
            #expect((try? RememberedScan(data: signed(Data(data.prefix(length))))) == nil)
        }
        let body = data.dropLast(32)
        for at in 12..<body.count {
            for value: UInt8 in [0xFF, 0x80] {
                var bytes = Data(body)
                bytes[at] = value
                guard let loaded = try? RememberedScan(data: signed(bytes)).snapshot else { continue }
                if at % 17 == 0 { _ = try await rescan(loaded, changes(fx, [])) }
            }
        }
    }
}
