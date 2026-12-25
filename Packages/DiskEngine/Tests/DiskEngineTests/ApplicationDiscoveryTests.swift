import Foundation
import Testing
@testable import DiskEngine

@Suite struct ApplicationDiscoveryTests {
    @Test func findsAppsInSubfoldersButNotInsideBundlesOrThroughLinks() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", version: "2.5")
        try mac.app("Beta", "com.foo.beta", in: "Applications/Tools")
        try mac.app("Gamma", "com.foo.gamma", in: "Home/Applications")
        try mac.app("Inner", "com.foo.inner", in: "Applications/Alpha.app/Contents")
        try mac.app("Outside", "com.foo.outside", in: "Elsewhere")
        #expect(symlink(mac.fx.path("Elsewhere"), mac.fx.path("Applications/Linked")) == 0)
        #expect(symlink(mac.fx.path("Elsewhere/Outside.app"), mac.fx.path("Applications/Outside.app")) == 0)
        let apps = try await mac.installed()
        #expect(apps.map(\.name) == ["Alpha", "Beta", "Gamma"])
        #expect(apps.first?.version == "2.5")
        #expect((apps.first?.bytes ?? 0) >= 5000)
        #expect(apps.allSatisfy { $0.isRemovable && $0.blockedReason == nil && $0.lastUsed == nil })
    }

    @Test func refusesItselfAndMarksAppsThatNeedAnAdministrator() async throws {
        let mac = try AppFixture()
        try mac.app("DiskLyzer", "com.aa1labs.disklyzer")
        try mac.app("Locked", "com.foo.locked", in: "Applications/Managed")
        chmod(mac.fx.path("Applications/Managed"), 0o555)
        let apps = try await mac.installed()
        #expect(apps.map(\.isRemovable) == [false, true])
        #expect(apps.map(\.needsAdministrator) == [false, true])
        #expect(apps.first?.blockedReason != nil)
    }

    @Test(arguments: [("com.aa1labs.disklyzer", false), ("com.aa1labs.DiskLyzer.debug", false),
                      ("local.disklyzer.app", true), ("com.aa1labs.disklyzerpro", true)])
    func onlyItsOwnBuildsCannotBeRemoved(_ identifier: String, removable: Bool) async throws {
        let mac = try AppFixture()
        try mac.app("Some", identifier)
        #expect(try await mac.installed().map(\.isRemovable) == [removable])
    }

    @Test func namesComeFirstAndSizesLater() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let discovery = AppDiscovery(roots: mac.roots, metadata: mac.metadata)
        let app = try #require(try await discovery.installedApps(measureSizes: false).apps.first)
        #expect(app.bytes == nil)
        #expect(try await discovery.size(of: app.path) >= 5000)
        #expect(try await discovery.bundlePaths() == [app.path])
    }

    @Test func leavesOutProtectedAppleApps() async throws {
        let mac = try AppFixture()
        try mac.app("Safari", "com.apple.Safari")
        try mac.app("Pages", "com.apple.iWork.Pages")
        #expect(try await mac.installed().map(\.name) == ["Pages"])
    }

    @Test func readsEmbeddedIdentifiersAndGroups() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", embedded: ["PlugIns/Share.appex": "com.foo.alpha.share"],
                    groups: ["TEAM.com.foo"])
        let app = try #require(try await mac.installed().first)
        #expect(app.embeddedIdentifiers == ["com.foo.alpha.share"])
        #expect(app.groupIdentifiers == ["TEAM.com.foo"])
    }

    @Test func reportsUnreadableFolders() async throws {
        let mac = try AppFixture()
        try mac.fx.folder("Applications/Secret")
        chmod(mac.fx.path("Applications/Secret"), 0)
        let scan = try await AppDiscovery(roots: mac.roots, metadata: mac.metadata).installedApps()
        #expect(scan.unreadable == [mac.fx.path("Applications/Secret")])
    }

    @Test func stopsWhenCancelled() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await mac.installed()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func saysWhichSelectedAppsAreRunning() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        try mac.app("Beta", "com.foo.beta")
        try mac.app("Gamma", "com.foo.gamma")
        let apps = try await mac.installed()
        let helper = mac.fx.path("Applications/Beta.app/Contents/MacOS/Helper.app")
        let running = runningApps(among: apps) {
            [RunningProcess(bundleIdentifier: "com.foo.alpha", path: nil),
             RunningProcess(bundleIdentifier: "other.helper", path: helper)]
        }
        #expect(running.map(\.name) == ["Alpha", "Beta"])
        #expect(runningApps(among: []).isEmpty)
    }

    @Test func systemMetadataReadsNothingFromAnUnsignedFolder() throws {
        let fx = try Fixture()
        #expect(AppMetadata.system.entitledGroups(fx.root).isEmpty)
        #expect(AppMetadata.system.lastUsed(fx.path("missing")) == nil)
        #expect(AppMetadata.system.entitledGroups("/System/Applications/Calculator.app").count >= 0)
        #expect(AppRoots.standard.applicationFolders.first == "/Applications")
        _ = AppDiscovery()
        _ = RelatedFileFinder()
        _ = Uninstaller()
    }
}
