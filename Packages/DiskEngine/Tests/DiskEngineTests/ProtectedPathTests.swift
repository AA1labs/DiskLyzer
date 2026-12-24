import Foundation
import Testing
@testable import DiskEngine

@Suite struct ProtectedPathTests {
    @Test func systemSubtreesAreProtected() {
        for root in ["/System", "/Library", "/usr", "/bin", "/sbin", "/private", "/dev", "/cores"] {
            #expect(ProtectedPaths.system.covers(root))
            #expect(ProtectedPaths.system.covers(root + "/deep/er"))
        }
        #expect(!ProtectedPaths.system.covers("/usrx"))
    }

    @Test func exactFoldersAreProtectedButNotTheirContents() {
        let home = NSHomeDirectory()
        let inHome = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures",
                      "Public", ".ssh", ".gnupg"]
            + ["Application Support", "Containers", "Group Containers", "Keychains", "Mail", "Messages",
               "Preferences", "Mobile Documents", "CloudStorage"].map { "Library/" + $0 }
        for path in ["/", "/Users", "/Applications", "/opt", "/Volumes", home] + inHome.map({ home + "/" + $0 }) {
            #expect(ProtectedPaths.system.covers(path), "\(path)")
        }
        #expect(!ProtectedPaths.system.covers(home + "/Documents/project"))
        #expect(!ProtectedPaths.system.covers("/Applications/Some.app"))
        #expect(!ProtectedPaths.system.covers(home + "/Library/Caches"))
        #expect(ProtectedPaths.system.covers("/applications"))
    }

    @Test func injectedRulesMarkScannedNodes() async throws {
        let fx = try Fixture()
        try fx.file("sys/inner/big.bin", size: 2_000_000)
        try fx.file("home/Documents/work/x")
        try fx.file("free/x")
        let protected = ProtectedPaths(subtrees: [fx.path("sys")], exact: [fx.path("home/Documents")])
        let snap = try await fx.scan(protected: protected)
        for path in ["sys", "sys/inner", "sys/inner/big.bin", "home/Documents"] {
            #expect(snap.node(path)?.assessment?.verdict == .keep, "\(path)")
        }
        #expect(snap.node("home/Documents/work")?.assessment == nil)
        #expect(snap.node("free")?.assessment == nil)
        #expect(snap.containsProtected(try #require(snap.node("home")).id))

        // Scanning from inside a protected subtree keeps the protection.
        let inside = try await fx.scan("sys/inner", protected: protected)
        #expect(inside.info(0)?.assessment?.verdict == .keep)
        #expect(inside.node("big.bin")?.assessment?.verdict == .keep)
    }

    @Test func gitMetadataAboveTheRootIsKept() async throws {
        let fx = try Fixture()
        try fx.folder(".git/objects/ab")
        #expect(try await fx.scan(".git/objects").node("ab")?.assessment?.verdict == .keep)
    }

    @Test func otherVolumesGetTheSameRules() throws {
        let fx = try Fixture()
        let mac = try fx.folder("mac")
        try fx.folder("mac/System/Library/CoreServices")
        try fx.folder("mac/Users/me")
        let data = try fx.folder("data")
        try fx.folder("data/Users/you")
        let rules = ProtectedPaths.standard(volumes: ["/", mac, data])
        // The fixture lies under /private, so the volume rules are checked on their own.
        let volumes = ProtectedPaths.volumeRules([mac, data])
        for path in ["/System", "/Library/x", "/usr", "/private/y", "/cores"] {
            #expect(volumes.covers(mac + path), "\(path)")
            #expect(!volumes.covers(data + path), "\(path)")
        }
        for home in [mac + "/Users/me", data + "/Users/you"] {
            for path in ["", "/Documents", "/.ssh", "/Library/Keychains"] {
                #expect(volumes.covers(home + path), "\(path)")
            }
            #expect(!volumes.covers(home + "/Documents/project"))
        }
        for root in [mac, data] {
            #expect(volumes.covers(root))
            #expect(volumes.covers(root + "/Users"))
            #expect(volumes.covers(root + "/Applications"))
        }
        #expect(rules.covers("/System/x"))
    }

    @Test func aBareRepositoryAboveTheRootIsKept() async throws {
        let fx = try Fixture()
        for part in ["HEAD", "refs/r", "objects/ab/o"] { try fx.file("backup/\(part)") }
        #expect(try await fx.scan("backup/objects").node("ab")?.assessment?.verdict == .keep)
        #expect(try await fx.scan("backup/objects/ab").info(0)?.assessment?.verdict == .keep)
    }

    @Test func nothingInsideAnAppBundleLooksSafe() async throws {
        let fx = try Fixture()
        try fx.write("Some.app/Contents/Resources/app/package.json", "{}")
        try fx.file("Some.app/Contents/Resources/app/node_modules/x")
        for root in ["Some.app/Contents/Resources", "Some.app/Contents/Resources/app"] {
            #expect(try await fx.scan(root).problems(in: 0).isEmpty)
        }
        // A checkout brings projects back.
        try fx.folder("Some.app/Contents/.git")
        #expect(try await fx.scan("Some.app/Contents/Resources").problems(in: 0).map(\.name) == ["node_modules"])
    }
}
