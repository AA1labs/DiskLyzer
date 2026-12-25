import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private struct Run {
    var found: [QuickCleanItem] = []
    var skipped: [String: QuickCleanSkip] = [:]
    var trash: [UInt64?] = []
}

private func finder(_ fx: Fixture, running: Set<String> = [], protected: ProtectedPaths = .none) -> QuickClean {
    QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"), runningBundleIDs: running,
               protected: protected)
}

private func run(_ quick: QuickClean, home: String) async -> Run {
    var out = Run()
    for await event in quick.find() {
        switch event {
        case .found(let item): out.found.append(item)
        case .skipped(let path, let why): out.skipped[String(path.dropFirst(home.count + 1))] = why
        case .trash(let bytes): out.trash.append(bytes)
        case .appCachesLeftOut, .progress: break
        }
    }
    return out
}

private func relative(_ fx: Fixture, _ items: [QuickCleanItem]) -> [String] {
    items.map { String($0.item.path.dropFirst(fx.path("home").count + 1)) }.sorted()
}

@Suite struct QuickCleanTests {
    @Test func everyLocationIsSafeByTheExistingRules() {
        for location in QuickCleanLocation.all {
            #expect(location.category?.verdict == .safe, "\(location.path)")
        }
        #expect(!QuickCleanLocation.all.map(\.path).contains("Library/Developer/Xcode/iOS DeviceSupport"))
    }

    @Test func findsOnlySafeLocations() async throws {
        let fx = try Fixture()
        let safe = ["Library/Developer/Xcode/DerivedData", "Library/Caches/Homebrew", ".npm/_cacache",
                    ".gradle/caches"]
        let other = ["Library/Caches/com.example.app", "Library/Developer/Xcode/iOS DeviceSupport",
                     ".cache/huggingface", "Documents", "work/node_modules"]
        for path in safe + other { try fx.file("home/\(path)/x", size: 200_000) }
        let out = await run(finder(fx), home: fx.path("home"))
        let sure = out.found.filter { !$0.isAppCache }
        #expect(relative(fx, sure) == safe.sorted())
        #expect(sure.allSatisfy { $0.bytes >= 200_000 && $0.category.verdict == .safe })
        #expect(sure.allSatisfy { $0.item.assessment?.verdict == .safe })
        // Anything that is not safe appears in the check-first app cache group only.
        #expect(out.found.filter { $0.category.verdict != .safe }.allSatisfy { $0.isAppCache })
        #expect(Set(out.found.map(\.item.id)).count == safe.count)
    }

    @Test func gitIncompleteAndProtectedLocationsAreSkipped() async throws {
        let fx = try Fixture()
        try fx.file("home/.cargo/registry/src/.git/x", size: 100)
        try fx.file("home/.npm/_cacache/locked/x", size: 100)
        try fx.file("home/.gradle/caches/x", size: 100)
        #expect(chmod(fx.path("home/.npm/_cacache/locked"), 0) == 0)
        let protected = ProtectedPaths(subtrees: [fx.path("home/.gradle")], exact: [])
        let out = await run(finder(fx, protected: protected), home: fx.path("home"))
        #expect(out.found.isEmpty)
        #expect(out.skipped == [".cargo/registry": .protected, ".npm/_cacache": .incomplete,
                                ".gradle/caches": .protected])
    }

    @Test func linkedLocationsAreNotFollowed() async throws {
        let fx = try Fixture()
        try fx.file("outside/_cacache/x", size: 100)
        try fx.file("outside/caches/x", size: 100)
        try fx.folder("home/.gradle")
        #expect(symlink(fx.path("outside"), fx.path("home/.npm")) == 0)
        #expect(symlink(fx.path("outside/caches"), fx.path("home/.gradle/caches")) == 0)
        let out = await run(finder(fx), home: fx.path("home"))
        #expect(out.found.isEmpty)
        #expect(out.skipped == [".npm/_cacache": .link, ".gradle/caches": .link])
    }

    @Test func cachesOfRunningAppsAreMarked() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Developer/Xcode/DerivedData/x", size: 100)
        try fx.file("home/.npm/_cacache/x", size: 100)
        let out = await run(finder(fx, running: ["com.apple.dt.Xcode"]), home: fx.path("home"))
        let marks = Dictionary(uniqueKeysWithValues: out.found.map { ($0.category, $0.runningApp) })
        #expect(marks[.xcode] == "com.apple.dt.Xcode")
        #expect(marks[.packages] == .some(nil))
        #expect(QuickCleanLocation.owner(name: "com.example.app", fixed: [], running: ["com.example.app"])
                == "com.example.app")
        #expect(QuickCleanLocation.owner(name: "pip", fixed: [], running: ["com.example.app"]) == nil)
    }

    @Test func theTrashIsReportedSeparately() async throws {
        let fx = try Fixture()
        try fx.folder("home")
        #expect(await run(finder(fx), home: fx.path("home")).trash == [0])
        try fx.file("home/.Trash/old/x", size: 300_000)
        let out = await run(finder(fx), home: fx.path("home"))
        #expect(out.found.isEmpty)
        #expect(try #require(out.trash.first ?? nil) >= 300_000)
        #expect(chmod(fx.path("home/.Trash/old"), 0) == 0)
        #expect(await run(finder(fx), home: fx.path("home")).trash == [nil])
    }

    @Test func cancellingEndsTheSearch() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/x", size: 100)
        try fx.file("home/.gradle/caches/x", size: 100)
        let looked = Mutex(0)
        var quick = finder(fx)
        quick.willLook = { _ in
            looked.withLock { $0 += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let out = await run(quick, home: fx.path("home"))
        #expect(out.found.isEmpty && out.trash.isEmpty)
        #expect(looked.withLock { $0 } == 1)
    }

    @Test func foundItemsAreDeletedByTheCleanerAndTheFreedSpaceIsMeasured() async throws {
        let fx = try Fixture()
        try fx.file("home/.npm/_cacache/a/x", size: 100)
        try fx.file("home/.gradle/caches/x", size: 100)
        let quick = finder(fx)
        let items = await run(quick, home: fx.path("home")).found
        try #require(items.count == 2)
        try #require(items.allSatisfy { $0.item.path.hasPrefix(fx.path("home") + "/") })
        // Changed after sizing, so it must stay.
        try fx.file("home/.gradle/caches/new", size: 100)
        let readings = Mutex<[UInt64]>([1_000, 5_000])
        let outcome = await quick.delete(items, freeSpace: { _ in readings.withLock { $0.removeFirst() } })
        #expect(outcome.freedBytes == 4_000)
        #expect(outcome.results.filter { $0.error == nil }.map(\.item.path) == [fx.path("home/.npm/_cacache")])
        #expect(!FileManager.default.fileExists(atPath: fx.path("home/.npm/_cacache")))
        #expect(FileManager.default.fileExists(atPath: fx.path("home/.gradle/caches/new")))
    }

    @Test func cachesOfRunningAppsAreNotDeleted() async throws {
        let fx = try Fixture()
        try fx.file("home/Library/Developer/Xcode/DerivedData/x", size: 100)
        let quick = QuickClean(home: fx.path("home"), trash: fx.path("home/.Trash"),
                               runningBundleIDs: ["com.apple.dt.Xcode"], protected: ProtectedPaths.none)
        let items = await run(quick, home: fx.path("home")).found
        try #require(items.map(\.runningApp) == ["com.apple.dt.Xcode"])
        #expect(await quick.delete(items).results.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fx.path("home/Library/Developer/Xcode/DerivedData/x")))
    }

    @Test func freedSpaceIsUnknownWhenItCannotBeRead() async throws {
        let fx = try Fixture()
        try fx.folder("home")
        let outcome = await finder(fx).delete([], freeSpace: { _ in nil })
        #expect(outcome.freedBytes == nil)
        #expect(QuickClean.volumeFreeSpace(fx.root) != nil)
    }
}
