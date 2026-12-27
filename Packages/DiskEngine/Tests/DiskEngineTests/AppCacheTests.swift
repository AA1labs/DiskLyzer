import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private let big = 10_500_000

private func app(_ name: String, _ id: String) -> InstalledApp {
    InstalledApp(name: name, bundleIdentifier: id, version: nil, path: "/Applications/\(name).app",
                 bytes: nil, lastUsed: nil, groupIdentifiers: [], embeddedIdentifiers: [],
                 needsAdministrator: false, blockedReason: nil, identity: .init(device: 0, inode: 0))
}

private func look(_ fx: Fixture, running: Set<String> = [], apps: [InstalledApp] = [])
    async -> (found: [QuickCleanItem], small: Int, smallBytes: UInt64) {
    let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: running,
                           protected: ProtectedPaths.none, apps: apps)
    var found: [QuickCleanItem] = []
    var left = (0, UInt64(0))
    for await event in quick.find() {
        if case .found(let item) = event { found.append(item) }
        if case .smallLeftOut(let count, let bytes) = event { left = (count, bytes) }
    }
    return (found, left.0, left.1)
}

@Suite struct AppCacheTests {
    @Test func identifiedCachesAreCheckFirst() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Caches/com.example.app/x", size: big)
        try fx.file("home/Library/Caches/Slack/x", size: big)
        let out = await look(fx, apps: [app("Slack", "com.tinyspeck.slackmacgap")])
        #expect(out.found.map(\.folderName).sorted() == ["Slack", "com.example.app"])
        #expect(out.found.allSatisfy { $0.kind == .appCache && $0.isCheckFirst && $0.category == .caches })
        #expect(out.found.allSatisfy { $0.item.assessment?.verdict == .checkFirst })
        let slack = try #require(out.found.first { $0.folderName == "Slack" })
        #expect(slack.appName == "Slack" && slack.appPath == "/Applications/Slack.app")
        #expect(slack.owners.contains("com.tinyspeck.slackmacgap"))
    }

    @Test func aCacheIsNamedAfterTheClosestApp() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Caches/com.example.browser.beta/x", size: big)
        let out = await look(fx, apps: [app("Browser", "com.example.browser"),
                                        app("Browser Beta", "com.example.browser.beta")])
        #expect(out.found.map(\.appName) == ["Browser Beta"])
    }

    @Test func safeListAndOwnFoldersAreNeverListedAndApplesAreLocked() async throws {
        let fx = try Fixture()
        let system = ["com.apple.Safari.SafeBrowsing", "group.com.apple.notes", "CloudKit", "FamilyCircle",
                      "GeoServices", "SiriTTS", "Xcode"]
        let never = ["com.aa1labs.disklyzer", "com.aa1labs.disklyzer.debug", ".hidden"]
        for name in system + never + ["Homebrew", "pip"] { try fx.file("home/Library/Caches/\(name)/x", size: big) }
        let out = await look(fx, apps: [app("Xcode", "com.apple.dt.Xcode")])
        // Homebrew and pip are listed once, as safe.
        #expect(out.found.filter { $0.lock == nil }.map(\.folderName).sorted() == ["Homebrew", "pip"])
        #expect(out.found.filter { $0.lock == .system }.map(\.folderName).sorted() == system.sorted())
        #expect(out.found.filter { $0.lock == nil }.allSatisfy { $0.kind == .tool && !$0.isCheckFirst })
    }

    @Test func ordinaryAppleAppsCanBeTicked() async throws {
        let fx = try Fixture()
        let names = ["com.apple.Safari", "com.apple.Music", "com.apple.podcasts", "com.apple.TV",
                     "com.apple.iBooksX", "com.apple.Maps", "com.apple.news"]
        for name in names { try fx.file("home/Library/Caches/\(name)/x", size: big) }
        let out = await look(fx, running: ["com.apple.Music"])
        #expect(out.found.count == names.count && out.found.allSatisfy { $0.lock == nil && $0.isCheckFirst })
        #expect(out.found.first { $0.folderName == "com.apple.Music" }?.runningApp != nil)
        #expect(out.found.first { $0.folderName == "com.apple.Safari" }?.appName == "Safari")
    }

    @Test func unknownOnesAreListedWithoutAnOwnerAndSmallOnesAreCounted() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Caches/SomethingOdd/x", size: big)
        try fx.file("home/Library/Caches/com.example.tiny/x", size: 100_000)
        try fx.file("home/Library/Caches/com.apple.tiny/x", size: 100_000)
        try fx.file("home/Library/Caches/loose-file", size: big)
        let out = await look(fx)
        let odd = try #require(out.found.first)
        #expect(out.found.count == 1 && odd.appName == nil && odd.owners.isEmpty && !odd.isIdentified)
        #expect(odd.kind == .appCache && odd.lock == nil)
        #expect(out.small == 2 && out.smallBytes >= 200_000)
    }

    @Test func anUnreadableAppleFolderIsNotReported() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Caches/com.apple.locked/x", size: big)
        #expect(chmod(fx.path("home/Library/Caches/com.apple.locked"), 0) == 0)
        let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: [],
                               protected: ProtectedPaths.none)
        for await event in quick.find() {
            if case .skipped(let path, _) = event { Issue.record("reported \(path)") }
        }
    }

    @Test func helpersAndVariantsOfRunningAppsCountAsRunning() async throws {
        let fx = try Fixture()
        for name in ["com.example.app", "com.example.other.ShipIt", "com.example.idle"] {
            try fx.file("home/Library/Caches/\(name)/x", size: big)
        }
        let out = await look(fx, running: ["com.example.app.helper", "com.example.other"])
        let running = Dictionary(uniqueKeysWithValues: out.found.map { ($0.folderName, $0.runningApp != nil) })
        #expect(running == ["com.example.app": true, "com.example.other.ShipIt": true, "com.example.idle": false])
        let idle = try #require(out.found.first { $0.folderName == "com.example.idle" })
        #expect(idle.openApp(among: ["com.example.idle"]) != nil)
        #expect(idle.openApp(among: ["com.example.idler"]) == nil)
    }

    @Test func linkedAndCheckedOutCachesAreNotOffered() async throws {
        let fx = try Fixture()
        try fx.file("outside/x", size: big)
        try fx.file("home/Library/Caches/com.example.git/.git/x", size: big)
        #expect(symlink(fx.path("outside"), fx.path("home/Library/Caches/com.example.link")) == 0)
        #expect(await look(fx).found.isEmpty)
    }
}

@Suite struct QuickCleanProgressTests {
    @Test func progressCountsEveryPlaceAndOnlyGoesUp() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/x", size: 100)
        try fx.file("home/Library/Caches/com.example.app/x", size: big)
        try fx.file("home/Library/Caches/Odd/x", size: 100)
        try fx.file("home/Library/Caches/Homebrew/x", size: 100)
        let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: [],
                               protected: ProtectedPaths.none)
        var seen: [QuickCleanProgress] = []
        for await event in quick.find() {
            if case .progress(let now) = event { seen.append(now) }
        }
        // The fixed places, two app cache folders and the Trash.
        let total = QuickClean.locationPaths.count + 3
        #expect(seen.allSatisfy { $0.total == total })
        #expect(seen.map(\.done) == Array(0...total))
        #expect(seen.first?.current != nil && seen.last?.current == nil)
        #expect(seen.contains { $0.current == "Trash" })
    }

    @Test func itemsCarryTheirPlaceFilesAndDate() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/a", size: 100)
        try fx.file("home/.npm/_cacache/b", size: 100)
        var found: [QuickCleanItem] = []
        let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: [],
                               protected: ProtectedPaths.none)
        for await event in quick.find() {
            if case .found(let item) = event { found.append(item) }
        }
        let item = try #require(found.first)
        #expect(item.location == ".npm/_cacache" && item.fileCount == 2 && item.modified != nil)
    }

    @Test func removalIsOneByOneAndAskedBeforeEach() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/x", size: 100)
        try fx.file("home/.gradle/caches/x", size: 100)
        let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: [],
                               protected: ProtectedPaths.none)
        var items: [QuickCleanItem] = []
        for await event in quick.find() {
            if case .found(let item) = event { items.append(item) }
        }
        try #require(items.count == 2)
        let asked = Mutex<[Int]>([])
        let outcome = await quick.delete(items, mayRemove: { index, _ in
            asked.withLock { $0.append(index) }
            return index == 0
        })
        #expect(asked.withLock { $0 } == [0, 1])
        #expect(outcome.results.map(\.item.path) == [items[0].item.path])
        #expect(FileManager.default.fileExists(atPath: items[1].item.path))
    }
}
