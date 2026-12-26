@testable import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

private final class FakeWatcher: ChangeSource {
    let state: WatchState
    private let found: ScanChanges?

    init(_ state: WatchState = .ready, found: ScanChanges? = ScanChanges()) {
        self.state = state
        self.found = found
    }

    func changes() async -> ScanChanges? { found }
}

/// Counts which way each scan went, and makes its watchers.
@MainActor private final class Scans {
    var full = 0
    var fast = 0
    var watched: [UInt64] = []
    var next = FakeWatcher()
    let defaults = UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!

    func model(store: ScanStore? = nil) -> AppModel {
        let model = AppModel(
            defaults: defaults,
            scanFolder: { url, control in
                MainActor.assumeIsolated { self.full += 1 }
                return DiskScanner().scan(root: url, control: control)
            },
            rescanFolder: { old, changes, control in
                MainActor.assumeIsolated { self.fast += 1 }
                return DiskScanner().rescan(from: old, changes: changes, control: control)
            },
            watch: { _, since in
                MainActor.assumeIsolated {
                    self.watched.append(since)
                    return self.next
                }
            },
            store: store)
        model.memory.delay = .seconds(60)
        return model
    }
}

@MainActor private func finish(_ model: AppModel) async {
    await model.scanTask?.value
    await model.layoutTask?.value
    await model.memory.finish()
}

@Suite @MainActor struct RescanAppTests {
    @Test func rescanUsesTheWatcherAndFullRescanDoesNot() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scans = Scans()
        let model = scans.model()
        model.scan(fixture.root)
        await finish(model)
        #expect(scans.full == 1 && scans.fast == 0 && scans.watched.count == 1)
        model.rescan()
        #expect(model.scanning != nil && model.snapshot == nil)
        await finish(model)
        #expect(scans.full == 1 && scans.fast == 1 && scans.watched.count == 2 && model.isComplete)
        // The start screen's button.
        model.showStart()
        model.scan(fixture.root)
        await finish(model)
        #expect(scans.fast == 2)
        model.fullRescan()
        await finish(model)
        #expect(scans.full == 2 && scans.fast == 2)
    }

    @Test(arguments: [WatchState.catchingUp, .unusable])
    func aWatcherThatIsNotReadyMeansAFullScan(state: WatchState) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scans = Scans()
        scans.next = FakeWatcher(state)
        let model = scans.model()
        model.scan(fixture.root)
        await finish(model)
        model.rescan()
        await finish(model)
        #expect(scans.full == 2 && scans.fast == 0)
    }

    @Test func aListThatCannotBeTrustedMeansAFullScan() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let scans = Scans()
        scans.next = FakeWatcher(found: nil)
        let model = scans.model()
        model.scan(fixture.root)
        await finish(model)
        model.rescan()
        await finish(model)
        #expect(scans.full == 2 && scans.fast == 0 && model.isComplete)
    }

    @Test func theWatcherGoesWithTheScan() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = Scans().model()
        model.scan(fixture.root)
        await finish(model)
        #expect(model.watcher != nil)
        model.closeScan()
        #expect(model.watcher == nil)
        model.scan(fixture.root)
        await finish(model)
        model.forgetLastScan()
        #expect(model.watcher == nil)
    }

    @Test func aRecentRememberedScanIsWatchedFromItsOwnEvent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = ScanStore(folder: FileManager.default.temporaryDirectory
            .appendingPathComponent("disklyzer-store-\(UUID().uuidString)", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: store.folder) }
        let scans = Scans()
        let first = scans.model(store: store)
        first.scan(fixture.root)
        await finish(first)
        let event = try #require(first.base?.eventID)
        let again = scans.model(store: store)
        await again.memory.loadTask?.value
        #expect(again.watcher != nil && scans.watched.last == event)
        again.scan(fixture.root)
        await finish(again)
        #expect(scans.fast == 1)

        let saved = try #require(store.read())
        let old = RememberedScan(snapshot: saved.snapshot, finished: .now - 2 * 86400, volume: saved.volume)
        try store.write(old.data())
        let watched = scans.watched.count
        let later = scans.model(store: store)
        await later.memory.loadTask?.value
        #expect(later.isComplete && later.watcher == nil && scans.watched.count == watched)
    }
}
