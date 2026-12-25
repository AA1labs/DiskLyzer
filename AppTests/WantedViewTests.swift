import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

@Suite @MainActor struct WantedViewTests {
    /// A scan of a made-up folder that the test drives.
    private struct Driven {
        let fixture: Fixture
        let fake: FakeScan
        let model: AppModel
        let snapshot: DiskSnapshot

        @MainActor init() async throws {
            fixture = try Fixture()
            snapshot = try await read(fixture)
            fake = FakeScan()
            model = fake.model()
        }

        @MainActor func finish() async {
            fake.send(snapshot, complete: true)
            await model.scanTask?.value
        }
    }

    @Test func withoutAScanItAsksFirst() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.open(.largeFiles)
        #expect(driven.model.scanNeededFor == .largeFiles && driven.model.screen == .start)
        #expect(driven.fake.scans == 0)
    }

    @Test(arguments: [AppModel.ViewMode.largeFiles, .duplicates])
    func theWantedViewOpensAfterTheScan(mode: AppModel.ViewMode) async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root, thenShow: mode)
        #expect(driven.model.status(of: .largeFiles) == .afterScan)
        #expect(driven.model.status(of: .duplicates) == .afterScan)
        await driven.finish()
        #expect(driven.model.screen == .browser && driven.model.viewMode == mode)
        // Duplicates still waits to be asked before it reads files.
        #expect(driven.model.duplicates.phase == .idle && driven.model.duplicates.task == nil)
    }

    @Test func theWishIsDroppedOnCancel() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root, thenShow: .largeFiles)
        driven.model.cancelScan()
        #expect(driven.model.wantedView == nil)
    }

    @Test func theWishIsDroppedOnFailure() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root, thenShow: .largeFiles)
        driven.fake.fail()
        await driven.model.scanTask?.value
        #expect(driven.model.wantedView == nil && driven.model.scanError != nil)
    }

    @Test func theWishIsDroppedByAnotherScan() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root, thenShow: .largeFiles)
        driven.model.scan(driven.fixture.root)
        #expect(driven.model.wantedView == nil)
    }

    @Test func openingTheChartEarlyDropsTheWish() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root, thenShow: .duplicates)
        driven.fake.send(driven.snapshot)
        try await until { driven.model.canOpenChart }
        driven.model.openChart()
        await driven.finish()
        #expect(driven.model.wantedView == nil && driven.model.viewMode == .sunburst)
    }

    @Test func withAFinishedScanItOpensAtOnce() async throws {
        let driven = try await Driven()
        defer { driven.fixture.remove() }
        driven.model.scan(driven.fixture.root)
        await driven.finish()
        for (tool, mode) in [(Tool.largeFiles, AppModel.ViewMode.largeFiles), (.duplicates, .duplicates)] {
            driven.model.showStart()
            #expect(driven.model.status(of: tool) == .blank)
            driven.model.open(tool)
            #expect(driven.model.screen == .browser && driven.model.viewMode == mode)
            #expect(driven.model.scanNeededFor == nil && driven.fake.scans == 1)
        }
    }
}
