import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!
}

/// A fixture and a made-up store beside it, both removed afterwards.
private struct Kept {
    let fixture: Fixture
    let store: ScanStore
    let defaults = freshDefaults()

    init() throws {
        fixture = try Fixture()
        store = ScanStore(folder: FileManager.default.temporaryDirectory
            .appendingPathComponent("disklyzer-store-\(UUID().uuidString)", isDirectory: true))
    }

    func remove() {
        fixture.remove()
        try? FileManager.default.removeItem(at: store.folder)
    }

    @MainActor func model(_ store: ScanStore?, ask: AskFunction? = nil) -> AppModel {
        let model = AppModel(ask: ask, cleaner: Cleaner(trash: { _ in nil }), defaults: defaults, store: store)
        model.memory.delay = .seconds(60)
        return model
    }

    @MainActor func scanned(_ url: URL? = nil) async -> AppModel {
        let model = model(store)
        await finish(url ?? fixture.root, in: model)
        return model
    }

    @MainActor func relaunched() async -> AppModel {
        let model = model(store)
        await model.memory.loadTask?.value
        await model.layoutTask?.value
        return model
    }

    @MainActor func finish(_ url: URL, in model: AppModel) async {
        model.scan(url)
        await model.scanTask?.value
        await model.layoutTask?.value
        await model.memory.finish()
    }
}

@MainActor private func node(_ name: String, in model: AppModel) -> NodeID? {
    model.snapshot?.children(of: 0).first { $0.name == name }?.id
}

private func mode(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return try #require(attributes[.posixPermissions] as? Int)
}

@Suite @MainActor struct RememberedAppTests {
    @Test func relaunchShowsTheScanWithoutScanning() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let first = await kept.scanned()
        let again = await kept.relaunched()
        #expect(again.screen == .start && again.scanTask == nil && again.isComplete)
        #expect(again.finishedScan?.path == first.rootURL?.resolvingSymlinksInPath().path)
        #expect(again.snapshot?.info(0)?.bytes == first.snapshot?.info(0)?.bytes)
        #expect(abs(again.scannedAt!.timeIntervalSince(first.scannedAt!)) < 0.001)
        #expect(again.snapshot?.isRemembered == true && again.base?.isRemembered == true)
        #expect(!again.map.layout.blocks.isEmpty)
        again.showResults()
        #expect(again.screen == .browser)
    }

    @Test func theFileIsPrivate() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        _ = await kept.scanned()
        #expect(try mode(kept.store.folder) == 0o700)
        #expect(try mode(kept.store.file) == 0o600)
        let values = try kept.store.file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: kept.store.folder.path) == ["last-scan.dlz"])
    }

    @Test func aLinkAtTheFileIsReplacedAndNotFollowed() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let other = kept.fixture.root.appendingPathComponent("media/movie.bin")
        try FileManager.default.createDirectory(at: kept.store.folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: kept.store.file, withDestinationURL: other)
        #expect(kept.store.read() == nil)
        _ = await kept.scanned()
        #expect(try Data(contentsOf: other).count == 2_000_000)
        #expect(kept.store.read() != nil)
    }

    @Test func noStoreMeansNoFile() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let model = kept.model(nil)
        await kept.finish(kept.fixture.root, in: model)
        #expect(!model.memory.remembers && model.memory.writing == nil && !model.hasUnfinishedWork)
        #expect(!FileManager.default.fileExists(atPath: kept.store.folder.path))
        #expect(LaunchOptions.store() == nil)
        #expect(LaunchOptions.store(arguments: ["app", "--shot", "a.png"], environment: [:]) == nil)
        #expect(LaunchOptions.store(arguments: ["app", "--store", "/made-up"], environment: [:])?.folder.path
            == "/made-up")
    }

    @Test func aScanStartedDuringTheLoadWins() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        _ = await kept.scanned()
        let model = kept.model(kept.store)
        let load = model.memory.loadTask
        model.scan(kept.fixture.root.appendingPathComponent("media"))
        await load?.value
        #expect(model.scanning != nil || model.rootURL?.lastPathComponent == "media")
        await model.scanTask?.value
        await model.memory.finish()
        #expect(model.rootURL?.lastPathComponent == "media" && model.snapshot?.isRemembered == false)
    }

    @Test func cancellingOrFailingBringsItBack() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let model = await kept.scanned()
        let bytes = model.snapshot?.info(0)?.bytes
        model.scan(kept.fixture.root.appendingPathComponent("media"))
        model.cancelScan()
        await model.memory.loadTask?.value
        #expect(model.isComplete && model.snapshot?.info(0)?.bytes == bytes && model.screen == .start)
        model.scan(kept.fixture.root.appendingPathComponent("not-there"))
        await model.scanTask?.value
        await model.memory.loadTask?.value
        #expect(model.scanError != nil && model.isComplete && model.snapshot?.info(0)?.bytes == bytes)
        #expect(model.snapshot?.isRemembered == true)
    }

    @Test func forgetAndTheSettingDeleteTheFile() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let model = await kept.scanned()
        #expect(model.canForgetScan && kept.store.exists)
        model.forgetLastScan()
        #expect(!kept.store.exists && !model.isComplete && model.rootURL == nil && model.screen == .start)
        #expect(!model.canForgetScan)
        await kept.finish(kept.fixture.root, in: model)
        #expect(kept.store.exists)
        model.setRemembering(false)
        #expect(!kept.store.exists && model.isComplete)
        await kept.finish(kept.fixture.root, in: model)
        #expect(!kept.store.exists)
        let again = await kept.relaunched()
        #expect(!again.memory.isOn && again.snapshot == nil)
        model.setRemembering(true)
        await model.memory.finish()
        #expect(kept.store.exists)
    }

    @Test func aRemovalIsSavedAndQuittingFinishesIt() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let model = await kept.scanned()
        let media = try #require(node("media", in: model))
        await model.moveToTrash([media])
        // Held back by the delay until quitting.
        #expect(model.hasUnfinishedWork && kept.store.read()?.snapshot.child(of: 0, named: "media") != nil)
        await model.finishBeforeQuitting()
        #expect(!model.hasUnfinishedWork)
        let saved = try #require(kept.store.read())
        #expect(saved.snapshot.child(of: 0, named: "media") == nil)
        #expect(saved.snapshot.child(of: 0, named: "project") != nil)
    }

    @Test func aChangedItemStaysAfterRelaunch() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        _ = await kept.scanned()
        try await Task.sleep(for: .milliseconds(20))
        try kept.fixture.write("media/new.bin", bytes: 10)
        let model = await kept.relaunched()
        let media = try #require(node("media", in: model))
        await model.moveToTrash([media])
        #expect(model.removal.errors[media] == "Changed since the scan. Rescan and review it again.")
        #expect(model.removal.records.isEmpty)
    }

    @Test func savedVolumeFiguresAreKept() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let volume = try #require(VolumeInfo.mounted().first).freeing(0)
        let model = await kept.scanned()
        let snapshot = try #require(model.snapshot)
        let old = volume.freeing(12_345)
        try kept.store.write(RememberedScan(snapshot: snapshot, finished: .now.addingTimeInterval(-7200),
                                            volume: old).data())
        let again = await kept.relaunched()
        #expect(again.volume?.free == old.free && again.volume?.total == old.total)
        #expect(again.isOldRememberedScan && !model.isOldRememberedScan)
        let media = try #require(node("media", in: again))
        await again.moveToTrash([media])
        #expect(again.volume?.free == old.free)
    }

    @Test func thePromptSaysWhenTheScanWasMade() async throws {
        let kept = try Kept()
        defer { kept.remove() }
        let fresh = await kept.scanned()
        let line = "These figures are from a scan made on "
        #expect(!fresh.prompt(for: "What?").contains(line))
        let again = await kept.relaunched()
        let date = try #require(again.scannedAt)
        #expect(again.prompt(for: "What?").contains(line + date.ISO8601Format()))
    }
}
