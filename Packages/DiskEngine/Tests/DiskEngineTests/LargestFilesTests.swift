import Foundation
import Testing
@testable import DiskEngine

@Suite struct LargestFilesTests {
    @Test func largestFirstWithinTheScope() async throws {
        let fx = try Fixture()
        try fx.file("a/small.bin", size: 1_200_000)
        try fx.file("a/deep/huge.bin", size: 5_000_000)
        try fx.file("b/mid.bin", size: 3_000_000)
        try fx.file("b/tiny.txt", size: 10)
        let snap = try await fx.scan()
        #expect(snap.largestFiles(in: 0, limit: 10).map(\.name) == ["huge.bin", "mid.bin", "small.bin"])
        #expect(snap.largestFiles(in: 0, limit: 2).map(\.name) == ["huge.bin", "mid.bin"])
        let a = try #require(snap.node("a")).id
        #expect(snap.largestFiles(in: a, limit: 10).map(\.name) == ["huge.bin", "small.bin"])
        let huge = try #require(snap.node("a/deep/huge.bin")).id
        #expect(snap.largestFiles(in: huge, limit: 10).map(\.id) == [huge])
        #expect(snap.largestFiles(in: 0, limit: 0).isEmpty)
        #expect(snap.largestFiles(in: 9999, limit: 5).isEmpty)
        #expect(snap.removing(a).largestFiles(in: 0, limit: 10).map(\.name) == ["mid.bin"])
    }

    @Test func tiesAreBrokenTheSameWayEveryTime() async throws {
        let fx = try Fixture()
        for i in 0..<6 { try fx.file("f\(i)", size: 2_000_000) }
        let snap = try await fx.scan()
        let all = snap.largestFiles(in: 0, limit: 6).map(\.id)
        #expect(all == all.sorted())
        #expect(snap.largestFiles(in: 0, limit: 3).map(\.id) == Array(all.prefix(3)))
    }

    @Test func rowsSayWhatIsInAPackageOrProtected() async throws {
        let fx = try Fixture()
        try fx.file("Tool.app/Contents/Frameworks/X.framework/lib", size: 2_000_000)
        try fx.file("Pics.photoslibrary/originals/p", size: 2_000_000)
        try fx.file("repo/sub/data", size: 2_000_000)
        try fx.folder("repo/.git")
        try fx.file("prot/data", size: 2_000_000)
        try fx.file("plain/data.app", size: 2_000_000)
        let snap = try await fx.scan(protected: ProtectedPaths(subtrees: [fx.path("prot")], exact: []))
        func id(_ path: String) throws -> NodeID { try #require(snap.node(path)).id }
        #expect(snap.enclosingPackage(of: try id("Tool.app/Contents/Frameworks/X.framework/lib"))
                == (try id("Tool.app")))
        #expect(snap.enclosingPackage(of: try id("Pics.photoslibrary/originals/p"))
                == (try id("Pics.photoslibrary")))
        #expect(snap.enclosingPackage(of: try id("plain/data.app")) == nil)
        #expect(snap.isInProtectedPlace(try id("repo/sub/data")))
        #expect(snap.isInProtectedPlace(try id("prot/data")))
        #expect(!snap.isInProtectedPlace(try id("plain/data.app")))
    }
}
