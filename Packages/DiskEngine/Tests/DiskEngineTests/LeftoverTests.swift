import Foundation
import Testing
@testable import DiskEngine

@Suite struct LeftoverTests {
    @Test func aGoneAppsFilesAreListedWithKindSizeAndIdentifier() async throws {
        let m = try LeftoverMac()
        let cache = try m.mac.data("Caches/com.gone.painter")
        let prefs = try m.mac.entry("Preferences/com.gone.painter.plist")
        let found = await swept(m.finder().find())
        #expect(Set(found.items.map(\.path)) == [cache, prefs])
        let item = try #require(found.item(cache))
        #expect(item.identifier == "com.gone.painter" && item.group == "com.gone.painter" && item.name == "Painter")
        #expect(item.kind == .related(.caches) && item.files == 1 && item.bytes >= 3000 && item.modified != nil)
        #expect(item.shared == nil)
        #expect(found.last?.done == found.last?.total)
    }

    @Test(arguments: [
        "Caches/com.apple.Safari", "Group Containers/group.com.apple.notes", "Containers/COM.APPLE.mail",
        "Group Containers/243LU875E5.groups.com.apple.podcasts", "Group Containers/ABCDE12345.com.apple.iwork",
        "Application Scripts/ABCDE12345.group.com.apple.stuff", "Group Containers/group.is.workflow.my.app",
        "Preferences/com.apple.finder.plist", "Caches/com.aa1labs.disklyzer",
        "Preferences/com.aa1labs.disklyzer.debug.plist",
        "Application Support/com.aa1labs.disklyzer",
    ])
    func appleAndOwnIdentifiersAreNeverListed(_ relative: String) async throws {
        let m = try LeftoverMac()
        try m.mac.data(relative)
        #expect(await swept(m.finder().find()).items.isEmpty)
    }

    @Test(arguments: [mode_t(0o000), 0o644])
    func aLibraryFolderThatCannotBeOpenedKeepsTheWarning(_ mode: mode_t) async throws {
        let m = try LeftoverMac()
        let cache = try m.mac.data("Caches/com.gone.painter")
        try m.mac.entry("Preferences/com.gone.painter.plist")
        let shut = (cache as NSString).deletingLastPathComponent
        let library = (shut as NSString).deletingLastPathComponent
        chmod(library + "/Preferences", mode)
        defer { chmod(library + "/Preferences", 0o755) }
        let found = await swept(m.finder().find())
        // ByHost is a folder of its own inside Preferences, so it is named too.
        #expect(Set(found.unreadable) == ["Preferences", "ByHost"] && found.items.map(\.path) == [cache])
    }

    @Test func plainNamesAreCountedAndNotListed() async throws {
        let m = try LeftoverMac()
        try m.mac.data("Application Support/Slack")
        try m.mac.data("Application Support/Google")
        try m.mac.data("Caches/Google")
        try m.mac.entry("Preferences/loginwindow.plist")
        try m.mac.entry("Preferences/ByHost/com.gone.tool.11111111-2222-3333-4444-555555555555.plist")
        let found = await swept(m.finder().find())
        #expect(found.identifiers == ["com.gone.tool"])
        #expect(found.plainNames == 3)
    }

    @Test func helpersExtensionsParentsAndGroupsOfAnInstalledAppAreExcluded() async throws {
        let m = try LeftoverMac()
        try m.mac.app("Writer", "com.made.writer",
                      embedded: ["PlugIns/Share.appex": "com.other.sharing"], groups: ["TEAM123456.com.else.shared"])
        for name in ["Caches/com.made.writer", "Caches/com.made.writer.helper", "Containers/com.other.sharing",
                     "Group Containers/TEAM123456.com.else.shared", "Caches/com.made.writer.ShipIt"] {
            try m.mac.data(name)
        }
        try m.mac.app("Child", "com.deep.suite.child")
        try m.mac.data("Caches/com.deep.suite")
        #expect(await swept(m.finder().find()).items.isEmpty)
    }

    @Test func theSameVendorOrTeamIsMarkedAsPossiblyShared() async throws {
        let m = try LeftoverMac()
        try m.mac.app("Writer", "com.made.writer", groups: ["TEAM123456.com.made.common"])
        try m.mac.data("Caches/com.made.painter")
        try m.mac.data("Group Containers/TEAM123456.net.elsewhere.stuff")
        try m.mac.data("Caches/com.gone.painter")
        let found = await swept(m.finder().find())
        let shared = Dictionary(uniqueKeysWithValues: found.items.map { ($0.identifier!, $0.shared != nil) })
        #expect(shared == ["com.made.painter": true, "net.elsewhere.stuff": true, "com.gone.painter": false])
    }

    @Test func anAppThatOnlyLaunchServicesOrSpotlightKnowsIsExcluded() async throws {
        let m = try LeftoverMac()
        let elsewhere = try m.mac.app("Hidden", "org.hidden.tool", in: "Elsewhere")
        m.registry.register("org.hidden.tool", at: elsewhere)
        m.registry.index("net.seen.viewer", at: try m.mac.app("Viewer", "net.seen.viewer", in: "Elsewhere"))
        m.registry.register("io.stale.gone", at: m.fx.path("Nowhere/Stale.app"))
        m.registry.register("de.binned.gone", at: try m.mac.app("Binned", "de.binned.gone", in: ".Trash"))
        for id in ["org.hidden.tool", "org.hidden.tool.helper", "net.seen.viewer", "io.stale.gone",
                   "de.binned.gone"] {
            try m.mac.data("Caches/\(id)")
        }
        #expect(await swept(m.finder().find()).identifiers == ["io.stale.gone", "de.binned.gone"])
    }

    @Test func anAppOnAnotherVolumeIsExcluded() async throws {
        let m = try LeftoverMac()
        try m.mac.app("Portable", "org.drive.portable", in: "Volumes/Stick/Tools")
        m.mount(m.fx.path("Volumes/Stick"))
        try m.mac.data("Caches/org.drive.portable")
        #expect(await swept(m.finder().find()).items.isEmpty)
    }

    @Test func runningProcessesPluginsAndLiveLaunchAgentsAreExcluded() async throws {
        let m = try LeftoverMac()
        try m.mac.data("Caches/org.busy.daemon")
        m.run(["org.busy.daemon"])
        try m.mac.plist("Home/Library/PreferencePanes/Pane.prefPane/Contents/Info.plist",
                        ["CFBundleIdentifier": "net.pane.settings"])
        try m.mac.data("Caches/net.pane.settings")
        let program = try m.fx.file("tools/agent", size: 10)
        try m.mac.plist("Home/Library/LaunchAgents/io.tool.agent.plist",
                        ["Label": "io.tool.agent", "ProgramArguments": [program]])
        try m.mac.plist("Home/Library/LaunchAgents/de.dead.agent.plist",
                        ["Label": "de.dead.agent", "Program": m.fx.path("tools/missing")])
        #expect(await swept(m.finder().find()).identifiers == ["de.dead.agent"])
    }

    @Test func linksAndProtectedPathsAreSkipped() async throws {
        let m = try LeftoverMac()
        let target = try m.mac.data("Caches/plainfolder")
        try FileManager.default.createSymbolicLink(
            atPath: m.fx.path("Home/Library/Caches/com.gone.linked"), withDestinationPath: target)
        let kept = try m.mac.data("Caches/com.gone.kept")
        let protected = ProtectedPaths(subtrees: [kept], exact: [])
        #expect(await swept(m.finder(protected: protected).find()).items.isEmpty)
    }

    @Test func incompleteDiscoveryIsSaidOutLoud() async throws {
        let m = try LeftoverMac()
        m.registry.failIndex()
        try m.fx.folder("Applications/Broken.app")
        let notes = await swept(m.finder().find()).notes
        #expect(notes.contains { $0.contains("Spotlight") })
        #expect(notes.contains { $0.contains("could not be read") })
    }

    @Test func removalChecksAgainAndUndoRestores() async throws {
        let m = try LeftoverMac()
        let back = try m.mac.data("Caches/com.back.again")
        let open = try m.mac.data("Caches/org.open.now")
        let changed = try m.mac.data("Caches/net.changed.since")
        let goes = try m.mac.data("Caches/io.gone.forgood")
        let finder = m.finder()
        let items = await swept(finder.find()).items
        try m.mac.app("Again", "com.back.again")
        m.run(["org.open.now"])
        try m.fx.file("Home/Library/Caches/net.changed.since/more", size: 100)
        let report = await finder.remove(items)
        #expect(report.results.filter { $0.error == nil }.map(\.item.path) == [goes])
        #expect(Set(report.skipped.map(\.path)) == [back, open, changed])
        #expect(!m.mac.exists(goes) && m.mac.exists(back) && m.mac.exists(open) && m.mac.exists(changed))
        #expect(await finder.restore(report).isEmpty)
        #expect(m.mac.exists(goes + "/blob"))
    }

    @Test func nothingOutsideTheLibraryFoldersIsMoved() async throws {
        let m = try LeftoverMac()
        try m.mac.data("Caches/com.gone.thing")
        let finder = m.finder()
        let item = try #require(await swept(finder.find()).items.first)
        let outside = try m.fx.file("Documents/keep", size: 10)
        let report = await finder.remove([item.moved(to: outside)])
        #expect(report.results.isEmpty && report.skipped.count == 1 && m.mac.exists(outside))
    }
}

extension FoundItem {
    func moved(to other: String) -> FoundItem {
        var copy = self
        copy.path = other
        return copy
    }
}
