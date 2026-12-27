import Foundation
import Synchronization
import Testing
@testable import DiskEngine

let bigCache = 10_500_000
private let support = "home/Library/Application Support"

func madeApp(_ name: String, _ id: String) -> InstalledApp {
    InstalledApp(name: name, bundleIdentifier: id, version: nil, path: "/Applications/\(name).app",
                 bytes: nil, lastUsed: nil, groupIdentifiers: [], embeddedIdentifiers: [],
                 needsAdministrator: false, blockedReason: nil, identity: .init(device: 0, inode: 0))
}

func quickCleaner(_ fx: Fixture, running: Set<String> = [], names: Set<String> = [],
                  apps: [InstalledApp] = [], containers: Bool = false) -> QuickClean {
    QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: running,
               protected: ProtectedPaths.none, apps: apps, runningNames: names, includesContainers: containers)
}

func foundItems(_ quick: QuickClean) async -> [QuickCleanItem] {
    var found: [QuickCleanItem] = []
    for await event in quick.find() {
        if case .found(let item) = event { found.append(item) }
    }
    return found
}

/// Paths below the home folder, sorted.
func below(_ fx: Fixture, _ items: [QuickCleanItem]) -> [String] {
    items.map { String($0.item.path.dropFirst(fx.path("home").count + 1)) }.sorted()
}

/// A Chromium profile folder below Application Support.
private func profile(_ fx: Fixture, _ name: String, caches: [String] = ["Cache", "Code Cache"]) throws {
    try fx.file("\(support)/\(name)/Preferences", size: 10)
    for cache in caches { try fx.file("\(support)/\(name)/\(cache)/x", size: bigCache) }
}

@Suite struct WebCacheTests {
    @Test func aCacheWithoutProfileEvidenceIsNeverOffered() async throws {
        let fx = try Fixture()
        try fx.file("\(support)/Plain/Cache/x", size: bigCache)
        // Evidence by name only: no GPUCache or Code Cache.
        try fx.file("\(support)/Half/Preferences", size: 10)
        try fx.file("\(support)/Half/Cache/x", size: bigCache)
        // GPUCache, but neither Local Storage nor Preferences.
        try fx.file("\(support)/Other/GPUCache/x", size: bigCache)
        try fx.file("\(support)/Other/Cache/x", size: bigCache)
        // Preferences is a folder, and Local Storage a file.
        try fx.folder("\(support)/Wrong/Preferences")
        try fx.file("\(support)/Wrong/Local Storage", size: 10)
        try fx.file("\(support)/Wrong/GPUCache/x", size: bigCache)
        try fx.file("home/Library/Cache/x", size: bigCache)
        #expect(await foundItems(quickCleaner(fx)).isEmpty)
    }

    @Test func eitherKindOfEvidenceMakesAProfile() async throws {
        let fx = try Fixture()
        try fx.folder("\(support)/Local/Local Storage")
        try fx.file("\(support)/Local/GPUCache/x", size: bigCache)
        try profile(fx, "Prefs/User/Data/Default", caches: ["Code Cache", "Service Worker/CacheStorage"])
        try profile(fx, "A/B/C/D/TooDeep")
        let found = await foundItems(quickCleaner(fx))
        let base = "Library/Application Support"
        #expect(below(fx, found) == ["\(base)/Local/GPUCache", "\(base)/Prefs/User/Data/Default/Code Cache",
                                     "\(base)/Prefs/User/Data/Default/Service Worker/CacheStorage"])
        #expect(found.allSatisfy { $0.kind == .webCache && $0.isCheckFirst && $0.lock == nil })
        #expect(Set(found.map(\.id)).count == 3)
    }

    @Test func onlyTheNamedCachesAreOffered() async throws {
        let fx = try Fixture()
        let allowed = ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
                       "ShaderCache", "GrShaderCache", "CachedData", "Service Worker/CacheStorage",
                       "Service Worker/ScriptCache"]
        let forbidden = ["Cookies", "Local Storage", "IndexedDB", "Session Storage", "databases", "File System",
                         "WebStorage", "Service Worker/Database", "User", "blob_storage"]
        try profile(fx, "Electron", caches: allowed + forbidden)
        let found = await foundItems(quickCleaner(fx))
        #expect(below(fx, found) == allowed.map { "Library/Application Support/Electron/\($0)" }.sorted())
    }

    @Test func systemAndOwnFoldersAreNotWalked() async throws {
        let fx = try Fixture()
        for name in ["MobileSync", "CloudDocs", "com.apple.thing", "FileProvider", "AddressBook",
                     "CallHistoryDB", "DiskLyzer"] {
            try profile(fx, "\(name)/Inner")
        }
        #expect(await foundItems(quickCleaner(fx)).isEmpty)
    }

    @Test func linksAreRefused() async throws {
        let fx = try Fixture()
        try fx.file("outside/x", size: bigCache)
        try profile(fx, "Real", caches: ["Code Cache"])
        #expect(symlink(fx.path("outside"), fx.path("\(support)/Real/Cache")) == 0)
        try fx.file("outside/profile/Preferences", size: 10)
        try fx.file("outside/profile/Code Cache/x", size: bigCache)
        #expect(symlink(fx.path("outside/profile"), fx.path("\(support)/Linked")) == 0)
        let found = await foundItems(quickCleaner(fx))
        #expect(below(fx, found) == ["Library/Application Support/Real/Code Cache"])
    }

    @Test func ownersAreFoundByAliasNameAndRunningName() async throws {
        let fx = try Fixture()
        for name in ["Code", "Google/Chrome", "Notion", "Mystery", "Tool"] {
            try profile(fx, name, caches: ["GPUCache"])
        }
        let apps = [madeApp("Visual Studio Code", "com.microsoft.VSCode"), madeApp("Google Chrome", "com.google.Chrome"),
                    madeApp("Tool", "com.example.tool")]
        let found = await foundItems(quickCleaner(fx, running: ["com.google.Chrome.helper"],
                                                  names: ["mystery"], apps: apps))
        let by = Dictionary(uniqueKeysWithValues: found.map { ($0.groupName ?? "", $0) })
        #expect(by["Visual Studio Code"]?.runningApp == nil && by["Visual Studio Code"]?.isIdentified == true)
        #expect(by["Google Chrome"]?.runningApp != nil && by["Google Chrome"]?.appName == "Google Chrome")
        #expect(by["Mystery"]?.runningApp != nil && by["Mystery"]?.appName == nil)
        #expect(by["Mystery"]?.isIdentified == false)
        #expect(by["Notion"]?.owners.contains("notion.id") == true && by["Notion"]?.appName == nil)
        #expect(by["Tool"]?.owners.contains("com.example.tool") == true)
    }
}

@Suite struct ContainerCacheTests {
    private func sample() throws -> Fixture {
        let fx = try Fixture()
        let caches = "Data/Library/Caches"
        try fx.file("home/Library/Containers/com.example.boxed/\(caches)/One/x", size: bigCache)
        try fx.file("home/Library/Containers/com.example.boxed/\(caches)/loose", size: bigCache)
        try fx.folder("home/Library/Containers/com.example.boxed/\(caches)/Empty")
        try fx.file("home/Library/Containers/com.apple.mail/\(caches)/Two/x", size: bigCache)
        try fx.file("home/Library/Containers/com.aa1labs.disklyzer/\(caches)/Three/x", size: bigCache)
        return fx
    }

    @Test func containersAreOffByDefault() async throws {
        let fx = try sample()
        #expect(await foundItems(quickCleaner(fx)).isEmpty)
    }

    @Test func withTheFlagOnlyTheChildFoldersAreOffered() async throws {
        let fx = try sample()
        let looked = Mutex<[String]>([])
        var quick = quickCleaner(fx, apps: [madeApp("Boxed", "com.example.boxed")], containers: true)
        quick.willLook = { place in looked.withLock { $0.append(place) } }
        let found = await foundItems(quick)
        #expect(below(fx, found) == ["Library/Containers/com.example.boxed/Data/Library/Caches/One"])
        #expect(found.first?.kind == .appCache && found.first?.appName == "Boxed")
        #expect(looked.withLock { $0 } == ["Library/Containers/com.example.boxed/Data/Library/Caches/One"])
    }
}

@Suite struct OldLogTests {
    private func log(_ fx: Fixture, _ name: String, days: Double, size: Int = 1000) throws {
        try fx.file("home/Library/Logs/\(name)", size: size)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)],
            ofItemAtPath: fx.path("home/Library/Logs/\(name)"))
    }

    @Test func onlyOldRealFilesAreOffered() async throws {
        let fx = try Fixture()
        try log(fx, "Tool/old.log", days: 31)
        try log(fx, "Tool/new.log", days: 29)
        try log(fx, "loose.log", days: 40)
        try log(fx, "a/b/c/deep.log", days: 40)
        try log(fx, "a/b/c/d/deeper.log", days: 40)
        try log(fx, "DiskLyzer/own.log", days: 40)
        try fx.file("outside/o.log", size: 1000)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -4e6)],
                                              ofItemAtPath: fx.path("outside/o.log"))
        #expect(symlink(fx.path("outside/o.log"), fx.path("home/Library/Logs/Tool/link.log")) == 0)
        #expect(symlink(fx.path("outside"), fx.path("home/Library/Logs/linked")) == 0)
        let found = await foundItems(quickCleaner(fx))
        #expect(below(fx, found) == ["Library/Logs/Tool/old.log", "Library/Logs/a/b/c/deep.log",
                                     "Library/Logs/loose.log"])
        #expect(found.allSatisfy { $0.kind == .log && $0.isCheckFirst && $0.bytes > 0 && $0.fileCount == 1 })
        #expect(found.first { $0.folderName == "old.log" }?.groupName == "Tool")
        #expect(Set(found.map(\.id)).count == 3)
    }

    @Test func aLogThatChangedAfterTheSearchStaysAndAnUnchangedOneGoes() async throws {
        let fx = try Fixture()
        try log(fx, "Tool/gone.log", days: 31)
        try log(fx, "Tool/written.log", days: 31)
        let quick = quickCleaner(fx)
        let found = await foundItems(quick)
        try #require(found.count == 2)
        try #require(found.allSatisfy { $0.item.path.hasPrefix(fx.path("home") + "/") })
        let handle = try #require(FileHandle(forWritingAtPath: fx.path("home/Library/Logs/Tool/written.log")))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more".utf8))
        try handle.close()
        let outcome = await quick.delete(found)
        #expect(outcome.results.filter { $0.error == nil }.map(\.item.path) == [fx.path("home/Library/Logs/Tool/gone.log")])
        #expect(FileManager.default.fileExists(atPath: fx.path("home/Library/Logs/Tool/written.log")))
        #expect(!FileManager.default.fileExists(atPath: fx.path("home/Library/Logs/Tool/gone.log")))
    }
}

@Suite struct PlacesTests {
    @Test func aLockedCacheIsNeverDeletedEvenIfPassed() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Caches/com.apple.thing/x", size: bigCache)
        let quick = quickCleaner(fx)
        let found = await foundItems(quick)
        try #require(found.map(\.lock) == [.system])
        #expect(await quick.delete(found).results.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fx.path("home/Library/Caches/com.apple.thing/x")))
    }

    @Test func idsAreUniqueAcrossKindsAndProgressCountsEveryPlace() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/x", size: 100)
        try fx.file("home/Library/Caches/com.example.app/x", size: bigCache)
        try profile(fx, "Electron", caches: ["Cache", "GPUCache"])
        try fx.file("home/Library/Containers/com.example.boxed/Data/Library/Caches/One/x", size: bigCache)
        try fx.file("home/Library/Logs/Tool/old.log", size: 100)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -4e6)],
                                              ofItemAtPath: fx.path("home/Library/Logs/Tool/old.log"))
        var found: [QuickCleanItem] = [], seen: [QuickCleanProgress] = []
        for await event in quickCleaner(fx, containers: true).find() {
            if case .found(let item) = event { found.append(item) }
            if case .progress(let now) = event { seen.append(now) }
        }
        #expect(found.count == 6 && Set(found.map(\.id)).count == 6)
        // The fixed places, four caches, the logs and the Trash.
        let total = QuickClean.locationPaths.count + 6
        #expect(seen.allSatisfy { $0.total == total })
        #expect(seen.map(\.done) == Array(0...total))
    }

    @Test func cancellingStopsTheSizing() async throws {
        let fx = try Fixture()
        for index in 0..<12 { try fx.file("home/Library/Caches/com.example.app\(index)/x", size: bigCache) }
        let looked = Mutex(0)
        var quick = quickCleaner(fx)
        quick.willLook = { _ in
            looked.withLock { $0 += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
        }
        #expect(await foundItems(quick).isEmpty)
        #expect(looked.withLock { $0 } == 1)
    }
}
