import DiskEngine
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

private let xcode = "com.apple.dt.Xcode"
private let derived = "Library/Developer/Xcode/DerivedData"

/// A made-up home folder. Nothing here reads or deletes anything of the real one.
final class SampleHome: Sendable {
    let fixture: Fixture
    private let open = Mutex<[String]>([])
    private let readings = Mutex<[UInt64]>([])
    let trashOpened = Mutex<[String]>([])
    let said = Mutex<[String]>([])
    private let asked = Mutex<(@MainActor () -> Void)?>(nil)
    /// Runs each time the running apps are asked for.
    func whenAsked(_ run: @escaping @MainActor () -> Void) { asked.withLock { $0 = run } }

    init() throws {
        fixture = try Fixture()
        for path in [".npm/_cacache/x", "\(derived)/x"] { try fixture.write("home/\(path)", bytes: 300_000) }
        for name in ["com.example.app", "com.example.chat"] {
            try fixture.write("home/Library/Caches/\(name)/x", bytes: 10_500_000)
        }
    }

    var home: String { fixture.root.appendingPathComponent("home").path }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: home + "/" + path) }
    func run(_ ids: [String]) { open.withLock { $0 = ids } }
    func read(_ values: [UInt64]) { readings.withLock { $0 = values } }

    @MainActor func model(find: QuickCleanModel.Find? = nil, apps: [InstalledApp] = [],
                          fullDiskAccess: Bool = false) -> QuickCleanModel {
        QuickCleanModel(
            home: home,
            running: { [self] in
                asked.withLock { $0 }?()
                return open.withLock { $0.map { RunningProcess(bundleIdentifier: $0, path: nil) } }
            },
            appName: { $0 == xcode ? "Xcode" : $0 },
            installed: { apps },
            freeSpace: { [self] _ in readings.withLock { $0.isEmpty ? nil : $0.removeFirst() } },
            openTrash: { [self] url in trashOpened.withLock { $0.append(url.path) } },
            announce: { [self] text in said.withLock { $0.append(text) } },
            fullDiskAccess: { fullDiskAccess },
            find: find)
    }
}

@MainActor private func found(_ sample: SampleHome) async -> QuickCleanModel {
    let model = sample.model()
    model.open()
    await model.task?.value
    return model
}

@MainActor func row(_ name: String, in model: QuickCleanModel) -> QuickCleanRow {
    (model.safeRows + model.cacheRows + model.lockedRows).first { $0.name == name }!
}

@Suite @MainActor struct QuickCleanScreenTests {
    @Test func safeItemsStartTickedAndAppCachesDoNot() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        sample.run([xcode, "com.example.chat.helper"])
        let model = await found(sample)
        #expect(model.safeRows.map(\.name).sorted() == ["Xcode build data", "npm cache"])
        #expect(model.cacheRows.map(\.name).sorted() == ["com.example.app", "com.example.chat"])
        #expect(model.isTicked(row("npm cache", in: model)))
        #expect(!model.isTicked(row("Xcode build data", in: model)))
        #expect(model.blockedNote(row("Xcode build data", in: model)) == "Xcode is open")
        #expect(model.blockedNote(row("com.example.chat", in: model)) == "Quit com.example.chat first")
        #expect(model.cacheRows.allSatisfy { !model.isTicked($0) })
        model.toggle(row("com.example.chat", in: model))
        #expect(model.selected.map(\.name) == ["npm cache"])
        model.openTrash()
        #expect(sample.trashOpened.withLock { $0 } == [sample.home + "/.Trash"])
    }

    @Test func openingAgainKeepsTheListAndItsTicks() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        model.toggle(row("npm cache", in: model))
        let gone = row("com.example.app", in: model)
        try FileManager.default.removeItem(atPath: gone.items[0].item.path)
        model.close()
        sample.run(["com.example.chat"])
        model.open(trashIsStale: true)
        #expect(!model.isFinding && model.checkedAt != nil && model.trash == .unknown)
        #expect(!model.isTicked(row("npm cache", in: model)) && !model.cacheRows.contains { $0.id == gone.id })
        #expect(model.blockedNote(row("com.example.chat", in: model)) != nil)
        model.checkAgain()
        #expect(model.isFinding)
        await model.task?.value
    }

    @Test func selectAllWorksOneSectionAtATime() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        #expect(model.tickState(.tool) == .all && model.tickState(.appCache) == .none)
        model.toggle(row("npm cache", in: model))
        #expect(model.tickState(.tool) == .some)
        model.toggleAll(.tool)
        #expect(model.tickState(.tool) == .all && model.cacheRows.allSatisfy { !model.isTicked($0) })
        model.toggleAll(.tool)
        #expect(model.selected.isEmpty)
        model.toggleAll(.appCache)
        #expect(model.tickState(.appCache) == .all && model.selected.count == 2)
        #expect(model.tickState(.tool) == .none && model.confirmation == nil)
        model.toggleAll(.appCache)
        #expect(model.selected.isEmpty)
    }

    @Test func selectAllSkipsLockedRows() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        sample.run([xcode, "com.example.chat"])
        let model = await found(sample)
        #expect(model.selectable(.tool).map(\.name) == ["npm cache"])
        #expect(model.tickState(.tool) == .all)
        model.toggleAll(.tool)
        model.toggleAll(.appCache)
        #expect(model.tickState(.appCache) == .all)
        #expect(model.selected.map(\.name) == ["com.example.app"])
    }

    @Test func selectAllLeavesARowLockedSinceTheSearchAsItWas() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        sample.run([xcode])
        model.refreshRunning()
        model.toggleAll(.tool)
        #expect(model.selected.isEmpty)
        sample.run([])
        model.refreshRunning()
        #expect(model.selected.map(\.name) == ["Xcode build data"])
    }

    @Test func cacheTicksAreNeverRemembered() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        model.toggle(row("com.example.app", in: model))
        model.toggle(row("npm cache", in: model))
        model.checkAgain()
        await model.task?.value
        #expect(!model.isTicked(row("com.example.app", in: model)))
        #expect(!model.isTicked(row("npm cache", in: model)))
    }

    @Test func nothingIsDeletedWithoutConfirmation() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        await model.confirm()
        #expect(sample.exists(".npm/_cacache") && model.outcome == nil)
        model.askToDelete()
        model.cancel()
        await model.confirm()
        #expect(sample.exists(".npm/_cacache"))
    }

    @Test func confirmationNamesAppCachesSeparatelyAndTheOutcomeSaysWhatWasFreed() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        model.toggle(row("com.example.app", in: model))
        model.askToDelete()
        let asked = try #require(model.confirmation)
        #expect(asked.safe.map(\.name).sorted() == ["Xcode build data", "npm cache"])
        #expect(asked.caches.map(\.name) == ["com.example.app"])
        sample.read([1_000, 4_001_000])
        await model.confirm()
        #expect(model.outcome?.title == "Freed 4 MB" && model.outcome?.failures.isEmpty == true)
        #expect(!sample.exists(".npm/_cacache") && !sample.exists("Library/Caches/com.example.app"))
        #expect(sample.exists("Library/Caches/com.example.chat"))
        #expect(model.safeRows.isEmpty && model.cacheRows.map(\.name) == ["com.example.chat"])
    }

    @Test func anAppOpenedAfterTheSearchIsLeftOutAndReported() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = await found(sample)
        model.toggle(row("com.example.app", in: model))
        model.askToDelete()
        sample.run([xcode, "com.example.app"])
        await model.confirm()
        #expect(sample.exists(derived) && sample.exists("Library/Caches/com.example.app"))
        #expect(!sample.exists(".npm/_cacache"))
        #expect(model.outcome?.title == "Freed: size unknown")
        #expect(model.outcome?.failures.map(\.reason).sorted()
                == ["Not removed: Quit com.example.app first", "Not removed: Xcode is open"])
    }

    @Test func aScanOfTheSameDiskIsOutOfDateAfterwards() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let store = UserDefaults(suiteName: "disklyzer-quick-\(UUID().uuidString)")!
        let app = AppModel(defaults: store, quick: sample.model())
        app.scan(URL(fileURLWithPath: sample.home))
        await app.scanTask?.value
        app.showQuickClean()
        #expect(app.screen == .quickClean)
        await app.quick.task?.value
        #expect(!app.isScanOutOfDate)
        app.quick.askToDelete()
        await app.quick.confirm()
        #expect(app.isScanOutOfDate)
    }

    @Test func quickCleanWaitsForARunningScan() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let store = UserDefaults(suiteName: "disklyzer-quick-\(UUID().uuidString)")!
        let app = AppModel(defaults: store, scanFolder: { _, _ in AsyncThrowingStream { _ in } },
                           quick: sample.model())
        app.scan(URL(fileURLWithPath: sample.home))
        app.showQuickClean()
        #expect(app.screen == .start && app.quick.task == nil)
        app.cancelScan()
    }

    @Test func lowDiskSpaceIsUnderTenPercent() {
        #expect(AppModel.isLowOnSpace(free: 9, total: 100))
        #expect(!AppModel.isLowOnSpace(free: 10, total: 100))
    }
}
