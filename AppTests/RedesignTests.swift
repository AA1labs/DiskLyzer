import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

/// The usual fixture, with something to check first beside what is safe.
private func mixed() throws -> Fixture {
    let fixture = try Fixture()
    try fixture.write("tool/__pycache__/deep/cache.bin", bytes: 1_100_000)
    return fixture
}

/// A trash folder inside the fixture, so that nothing reaches the real one.
private func fakeTrash(_ fixture: Fixture) -> Cleaner {
    let bin = fixture.root.appendingPathComponent("fake-trash")
    return Cleaner(trash: { url in
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let kept = bin.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: kept)
        return kept
    })
}

@MainActor private func scanned(_ fixture: Fixture) async -> AppModel {
    let store = UserDefaults(suiteName: "disklyzer-redesign-\(UUID().uuidString)")!
    let model = AppModel(cleaner: fakeTrash(fixture), defaults: store)
    model.removal.settle = .zero
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    return model
}

@MainActor private func node(_ path: String, in model: AppModel) throws -> NodeID {
    try path.split(separator: "/").reduce(NodeID(0)) { parent, name in
        try #require(model.snapshot?.children(of: parent).first { $0.name == name }).id
    }
}

private func exists(_ fixture: Fixture, _ path: String) -> Bool {
    FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(path).path)
}

@Suite @MainActor struct MapVerdictTests {
    @Test func blocksInsideAFlaggedFolderTakeItsVerdict() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let modules = try node("project/node_modules", in: model)
        let lib = try node("project/node_modules/lib", in: model)
        let cache = try node("tool/__pycache__", in: model)
        let deep = try node("tool/__pycache__/deep", in: model)
        #expect(model.map.verdicts["\(modules)"] == .safe && model.map.verdicts["\(lib)"] == .safe)
        #expect(model.map.verdicts["\(cache)"] == .checkFirst && model.map.verdicts["\(deep)"] == .checkFirst)
        #expect(model.map.verdicts["\(try node("project", in: model))"] == nil)
        #expect(model.map.verdicts["\(try node("repo", in: model))"] == nil)
        #expect(model.map.inherited == nil)
    }

    @Test func viewingInsideAFlaggedFolderKeepsItsVerdict() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let lib = try node("project/node_modules/lib", in: model)
        model.enter(lib)
        await model.layoutTask?.value
        #expect(model.map.inherited == .safe && !model.map.layout.blocks.isEmpty)
        #expect(model.map.layout.blocks.allSatisfy { model.map.verdicts[$0.id] == .safe })
    }

    @Test func totalsCountNestedItemsOnce() {
        let found = Freeable.of([
            (verdict: .safe, bytes: 100, trail: [0, 1]),
            (verdict: .checkFirst, bytes: 40, trail: [0, 1, 2]),
            (verdict: .checkFirst, bytes: 7, trail: [0, 3]),
            (verdict: .safe, bytes: 5, trail: [0, 3, 4]),
        ])
        #expect(found == Freeable(safe: 100, check: 7))
        #expect(found.total == 107)
    }

    @Test func totalsFollowWhatIsInTheTrash() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let before = model.map.freeable
        let modules = try node("project/node_modules", in: model)
        #expect(before.safe == model.snapshot?.info(modules)?.bytes && before.check > 0)
        await model.moveToTrash([modules])
        #expect(model.map.freeable == Freeable(safe: 0, check: before.check))
        await model.undo([modules])
        #expect(model.map.freeable == before)
    }
}

@Suite @MainActor struct MoveAllSafeTests {
    @Test func movesOnlyTheSafeItemsAndUndoAllRestoresThem() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        try fixture.write("other/package.json", bytes: 10)
        try fixture.write("other/node_modules/x.bin", bytes: 1_200_000)
        let model = await scanned(fixture)
        #expect(model.safeToMove.count == 2 && model.safeToUndo.isEmpty)
        await model.moveAllSafe()
        #expect(!exists(fixture, "project/node_modules") && !exists(fixture, "other/node_modules"))
        #expect(exists(fixture, "tool/__pycache__") && exists(fixture, "media") && exists(fixture, "repo"))
        #expect(model.safeToMove.isEmpty && model.safeToUndo.count == 2)
        #expect(model.map.freeable.safe == 0 && model.map.freeable.check > 0)
        await model.undoAllSafe()
        #expect(exists(fixture, "project/node_modules/lib/big.bin") && exists(fixture, "other/node_modules/x.bin"))
        #expect(model.safeToMove.count == 2 && model.safeToUndo.isEmpty)
    }

    @Test func aQuickSecondClickDoesNothing() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        model.removal.settle = .seconds(60)
        await model.moveAllSafe()
        await model.undoAllSafe()
        #expect(!exists(fixture, "project/node_modules") && model.safeToUndo.count == 1)
    }

    @Test func anItemThatCannotBeRemovedIsLeftAndItsReasonShown() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let modules = try node("project/node_modules", in: model)
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("project/node_modules"))
        await model.moveAllSafe()
        let info = try #require(model.snapshot?.info(modules))
        #expect(model.removalNote(info)?.isEmpty == false)
        #expect(model.safeToUndo.isEmpty)
    }

    @Test func nothingIsOfferedForAnotherFolder() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        await model.moveAllSafe()
        model.enter(try node("media", in: model))
        await model.layoutTask?.value
        #expect(model.safeToUndo.isEmpty)
    }
}

@Suite @MainActor struct SidePanelTests {
    @Test func toFreeIsTheDefaultOnceTheScanEnds() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let fake = FakeScan()
        let model = fake.model()
        let tree = try await read(fixture)
        model.scan(fixture.root)
        #expect(model.tab == .toFree && model.shownTab == .all)
        fake.send(tree, complete: true)
        await model.scanTask?.value
        #expect(model.shownTab == .toFree)
    }

    @Test func aPickedTabStays() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let fake = FakeScan()
        let model = fake.model()
        let tree = try await read(fixture)
        model.scan(fixture.root)
        model.tab = .all
        fake.send(tree, complete: true)
        await model.scanTask?.value
        #expect(model.shownTab == .all)
        model.scan(fixture.root)
        #expect(model.tab == .toFree)
        model.cancelScan()
    }

    @Test func thePathStartsAtAllDisks() async throws {
        let fixture = try mixed()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        model.enter(try node("project", in: model))
        #expect(model.pathTitles == ["All disks", fixture.root.lastPathComponent, "project"])
    }
}
