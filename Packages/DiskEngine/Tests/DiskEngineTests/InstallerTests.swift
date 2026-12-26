import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private final class Home: Sendable {
    let mac: AppFixture
    private let mounted = Mutex<[String]?>([])

    init() throws { mac = try AppFixture() }

    var fx: Fixture { mac.fx }
    func mount(_ paths: [String]?) { mounted.withLock { $0 = paths } }

    func finder(cloud: Set<String> = []) -> InstallerFinder {
        let roots = mac.roots
        let metadata = mac.metadata
        return InstallerFinder(
            home: fx.path("Home"),
            installed: { (try? await AppDiscovery(roots: roots, metadata: metadata).installedApps().apps) ?? [] },
            mounted: { [self] in mounted.withLock { $0 } },
            cleaner: Cleaner(trash: { [self] url in
                let target = URL(fileURLWithPath: fx.path("Trash/\(UUID().uuidString)"))
                try FileManager.default.moveItem(at: url, to: target)
                return target
            }),
            protected: ProtectedPaths.none, isLocal: { !cloud.contains(($0 as NSString).lastPathComponent) })
    }

    @discardableResult func file(_ relative: String) throws -> String {
        try fx.file("Home/" + relative, size: 5000)
    }
}

@Suite struct InstallerTests {
    @Test func installersInDownloadsAndDesktopAreListed() async throws {
        let h = try Home()
        let wanted = try [
            h.file("Downloads/a.dmg"), h.file("Downloads/b.PKG"), h.file("Desktop/c.iso"),
            h.file("Downloads/one/two/d.ipsw"), h.file("Desktop/e.xip"),
        ]
        try h.file("Downloads/f.mpkg/Contents/x")
        for other in ["Downloads/notes.zip", "Downloads/a.txt", "Documents/g.dmg", "Downloads/1/2/3/4/deep.dmg",
                      "Downloads/repo/.git/HEAD", "Downloads/repo/h.dmg", "Downloads/Some.app/Contents/i.dmg"] {
            try h.file(other)
        }
        try FileManager.default.createSymbolicLink(
            atPath: h.fx.path("Home/Downloads/link.dmg"), withDestinationPath: wanted[0])
        let found = await swept(h.finder().find())
        #expect(Set(found.items.map(\.path)) == Set(wanted + [h.fx.path("Home/Downloads/f.mpkg")]))
        let item = try #require(found.item(wanted[0]))
        #expect(item.kind == .installer && item.bytes >= 5000 && item.created != nil && item.installedName == nil)
    }

    @Test func mountedImagesAndCloudFilesAreLeftOutAndSaid() async throws {
        let h = try Home()
        let mounted = try h.file("Downloads/open.dmg")
        try h.file("Downloads/cloud.dmg")
        let kept = try h.file("Downloads/kept.dmg")
        h.mount([mounted])
        let found = await swept(h.finder(cloud: ["cloud.dmg"]).find())
        #expect(found.items.map(\.path) == [kept])
        #expect(found.notes.contains { $0.contains("open.dmg") && $0.contains("mounted") })
        #expect(found.notes.contains { $0.contains("iCloud") })
    }

    @Test func unknownMountsLeaveDiskImagesOut() async throws {
        let h = try Home()
        try h.file("Downloads/a.dmg")
        let package = try h.file("Downloads/b.pkg")
        h.mount(nil)
        let found = await swept(h.finder().find())
        #expect(found.items.map(\.path) == [package] && !found.notes.isEmpty)
    }

    @Test func aFolderThatCannotBeReadIsReportedAndNotShownAsEmpty() async throws {
        let h = try Home()
        try h.file("Downloads/a.dmg")
        try h.fx.folder("Home/Desktop")
        chmod(h.fx.path("Home/Downloads"), 0o000)
        defer { chmod(h.fx.path("Home/Downloads"), 0o755) }
        let found = await swept(h.finder().find())
        #expect(found.unreadable == ["Downloads"] && found.items.isEmpty)
    }

    @Test(arguments: [mode_t(0o000), 0o644])
    func aFolderClosedByItsOwnPermissionsIsOnlyNoted(_ mode: mode_t) async throws {
        let h = try Home()
        let kept = try h.file("Downloads/a.dmg")
        let other = try h.file("Desktop/b.pkg")
        try h.file("Downloads/Shut/c.dmg")
        try h.file("Desktop/Also Shut/d.dmg")
        let closed = [h.fx.path("Home/Downloads/Shut"), h.fx.path("Home/Desktop/Also Shut")]
        closed.forEach { chmod($0, mode) }
        defer { closed.forEach { chmod($0, 0o755) } }
        let found = await swept(h.finder().find())
        #expect(Set(found.items.map(\.path)) == [kept, other] && found.unreadable.isEmpty)
        #expect(found.notes == ["Left out, as their permissions do not allow opening them: "
                                + "\"Shut\", \"Also Shut\"."])
    }

    @Test func aDownloadsFolderThatOnlyListsNamesIsStillReported() async throws {
        let h = try Home()
        try h.file("Downloads/a.dmg")
        chmod(h.fx.path("Home/Downloads"), 0o644)
        defer { chmod(h.fx.path("Home/Downloads"), 0o755) }
        let found = await swept(h.finder().find())
        #expect(found.unreadable == ["Downloads"] && found.items.isEmpty && found.notes.isEmpty)
    }

    @Test func privacyBlockingIsToldApartFromPermissions() {
        #expect(FolderListing.failure(EACCES) == .closed)
        #expect(FolderListing.failure(EPERM) == .unreadable)
        #expect(FolderListing.failure(ENOENT) == .missing)
    }

    @Test(arguments: [
        "Paper Plane-2.4.1-arm64.dmg", "paper_plane_v3_x86_64.pkg", "PaperPlane (1).dmg",
        "Paper.Plane.universal.dmg",
    ])
    func aCarefulNameMatchFindsTheInstalledApp(_ file: String) {
        #expect(InstallerName.match(file, apps: ["Paper Plane", "Notes"]) == "Paper Plane")
    }

    @Test(arguments: [
        "Paper.dmg", "PaperPlanes.dmg", "Paper Plane Pro.dmg", "PaperPlaneHelper-1.0.dmg", "Plane.dmg", "2.0.dmg",
    ])
    func nearMissNamesDoNotMatch(_ file: String) {
        #expect(InstallerName.match(file, apps: ["Paper Plane"]) == nil)
    }

    @Test func anImageMountedAfterTheSearchStaysAndUndoRestores() async throws {
        let h = try Home()
        let late = try h.file("Downloads/late.dmg")
        let goes = try h.file("Downloads/goes.pkg")
        let finder = h.finder()
        let items = await swept(finder.find()).items
        h.mount([late])
        let report = await finder.remove(items)
        #expect(report.skipped.map(\.path) == [late] && !h.mac.exists(goes) && h.mac.exists(late))
        #expect(await finder.restore(report).isEmpty)
        #expect(h.mac.exists(goes))
    }
}
