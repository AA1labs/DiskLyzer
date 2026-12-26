import Foundation
import Testing
@testable import DiskEngine

@Suite struct UninstallerTests {
    @Test func movesAppAndTickedItemsThenRestoresEverything() async throws {
        let mac = try AppFixture()
        let app = try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        let pref = try mac.entry("Preferences/com.foo.alpha.plist")
        let apps = try await mac.installed()
        let items = try await mac.related(["com.foo.alpha"]).items
        let uninstaller = mac.uninstaller()
        let report = await uninstaller.remove(apps: apps, items: items)
        #expect(report.skipped.isEmpty && report.results.allSatisfy { $0.error == nil })
        #expect(mac.trashLog.paths.first == app)
        #expect(![app, cache, pref].contains { mac.exists($0) })
        #expect(await uninstaller.restore(report).isEmpty)
        #expect([app, cache, pref].allSatisfy { mac.exists($0) })
        #expect(await uninstaller.restore(report).count == 3)
    }

    @Test func failedBundleMoveKeepsItsRelatedFiles() async throws {
        let mac = try AppFixture()
        let app = try mac.app("Alpha", "com.foo.alpha", groups: ["TEAM.shared"])
        let other = try mac.app("Beta", "com.foo.beta", groups: ["TEAM.shared"])
        let cache = try mac.data("Caches/com.foo.alpha")
        let group = try mac.data("Group Containers/TEAM.shared")
        let betaCache = try mac.data("Caches/com.foo.beta")
        let apps = try await mac.installed()
        let items = try await mac.related(["com.foo.alpha", "com.foo.beta"]).items
        let report = await mac.uninstaller(refusing: "Alpha.app").remove(apps: apps, items: items)
        #expect(report.results.first { $0.item.path == app }?.error != nil)
        #expect([app, cache, group].allSatisfy { mac.exists($0) })
        #expect(![other, betaCache].contains { mac.exists($0) })
        #expect(Set(report.skipped.map(\.path)) == [cache, group])
    }

    @Test func itemsOfAnAppThatIsNotBeingRemovedStay() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        let items = try await mac.related(["com.foo.alpha"]).items
        let report = await mac.uninstaller().remove(apps: [], items: items)
        #expect(report.results.isEmpty && report.skipped.map(\.path) == [cache])
        #expect(mac.exists(cache))
    }

    @Test func protectedAndOutOfPlaceItemsStayBlockedAtRemoval() async throws {
        let mac = try AppFixture()
        let app = try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        let apps = try await mac.installed()
        let found = try #require(try await mac.related(["com.foo.alpha"]).item(cache))
        let stray = found.moved(to: try mac.data("Caches/com.foo.alpha/deep"))
        let guarded = ProtectedPaths(subtrees: [cache], exact: [])
        let report = await mac.uninstaller(protected: guarded).remove(apps: apps, items: [found, stray])
        #expect(mac.trashLog.paths == [app])
        #expect(report.skipped.count == 2 && mac.exists(cache))
    }

    @Test func replacedItemsAreRefusedByTheCleaner() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        let apps = try await mac.installed()
        let items = try await mac.related(["com.foo.alpha"]).items
        #expect(rename(cache, cache + ".old") == 0)
        try mac.data("Caches/com.foo.alpha")
        let report = await mac.uninstaller().remove(apps: apps, items: items)
        #expect(report.results.last?.error != nil && mac.exists(cache))
    }

    @Test func cancellingMovesNothing() async throws {
        let mac = try AppFixture()
        let app = try mac.app("Alpha", "com.foo.alpha")
        let apps = try await mac.installed()
        let report = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await mac.uninstaller().remove(apps: apps, items: [])
        }.value
        #expect(report.results.isEmpty && report.skipped.map(\.path) == [app])
        #expect(mac.exists(app))
    }
}
