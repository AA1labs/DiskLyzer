@testable import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// A running scan of the fixture, driven by hand.
@MainActor private struct Live {
    let fixture: Fixture
    let fake = FakeScan()
    let model: AppModel
    let snapshot: DiskSnapshot

    init() async throws {
        fixture = try Fixture()
        snapshot = try await read(fixture)
        model = fake.model()
        model.liveRefresh = .zero
        model.scan(fixture.root)
    }

    func id(_ name: String, under parent: NodeID = 0) throws -> NodeID {
        try #require(snapshot.children(of: parent).first { $0.name == name }).id
    }

    /// Sends an update and waits until the model has taken it.
    func send(_ tree: DiskSnapshot? = nil, finished: Set<NodeID> = []) async throws {
        let mark = "/mark/\(UUID().uuidString)"
        fake.send(tree ?? snapshot, folder: mark, finished: finished)
        try await until { model.scanning?.folder == mark }
        await model.layoutTask?.value
    }

    func finish() async {
        fake.send(snapshot, complete: true)
        await model.scanTask?.value
        await model.layoutTask?.value
    }

    /// The same tree after much more has been found in `media`.
    func grown() async throws -> DiskSnapshot {
        try fixture.write("media/more.bin", bytes: 4_000_000)
        return try await read(fixture)
    }
}

@Suite @MainActor struct LiveScanTests {
    @Test func eachRowSaysWhetherItIsWaitingReadingOrFinished() {
        let waiting = LiveFolder(id: 1, name: "a", bytes: 0, isFinished: false)
        let reading = LiveFolder(id: 2, name: "b", bytes: 2000, isFinished: false)
        let finished = LiveFolder(id: 3, name: "c", bytes: 2000, isFinished: true)
        let empty = LiveFolder(id: 4, name: "d", bytes: 0, isFinished: true)
        #expect([waiting, reading, finished, empty].map(\.state) == [.waiting, .reading, .finished, .finished])
        #expect(waiting.sizeText == "Waiting" && reading.sizeText == Format.bytes(2000) + " so far")
        #expect(finished.sizeText == Format.bytes(2000) && empty.sizeText == Format.bytes(0))
        #expect(waiting.spokenLabel == "a, waiting")
        #expect(reading.spokenLabel == "b, \(Format.bytes(2000)) so far, still reading")
        #expect(finished.spokenLabel == "c, \(Format.bytes(2000)), finished")
    }

    @Test func theOrderIsHeldWhileThePointerIsOverTheList() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        live.model.liveSortInterval = .zero
        try await live.send()
        live.model.holdLiveOrder(true)
        let grown = try await live.grown()
        try await live.send(grown)
        #expect(live.model.liveFolders.map(\.name) == ["project", "media", "repo"])
        #expect(live.model.liveFolders[1].bytes > live.model.liveFolders[0].bytes)
        // Leaving sorts at once, without waiting for the next update.
        live.model.liveSortInterval = .seconds(3600)
        live.model.holdLiveOrder(false)
        #expect(live.model.liveFolders.map(\.name) == ["media", "project", "repo"])
    }

    @Test func clickingARowOpensThatFolderReadsItFirstAndLetsTheOrderGo() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        live.model.liveSortInterval = .zero
        try await live.send()
        live.model.holdLiveOrder(true)
        let row = try #require(live.model.liveFolders.last)
        live.model.openChart(row.id)
        #expect(live.model.screen == .browser && live.model.navigation.current == row.id)
        #expect(live.fake.control?.priority == row.id)
        // The list is gone, so nothing will say that the pointer has left it.
        live.model.showStart()
        try await live.send(try await live.grown())
        #expect(live.model.liveFolders.first?.name == "media")
    }

    @Test func theRootFoldersAreListedLargestFirstWithTheirState() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        #expect(live.model.liveFolders.isEmpty && !live.model.canOpenChart)
        try await live.send(finished: [live.id("media")])
        #expect(live.model.liveFolders.map(\.name) == ["project", "media", "repo"])
        #expect(live.model.liveFolders.map(\.isFinished) == [false, true, false])
        #expect(live.model.liveFolders.first?.bytes == live.snapshot.info(try live.id("project"))?.bytes)
        #expect(live.model.screen == .start && live.model.canOpenChart)
    }

    @Test func theListIsSortedAgainOnlyNowAndThen() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        live.model.liveSortInterval = .seconds(3600)
        try await live.send()
        let grown = try await live.grown()
        try await live.send(grown)
        #expect(live.model.liveFolders.map(\.name) == ["project", "media", "repo"])
        #expect((live.model.liveFolders[1].bytes) > live.model.liveFolders[0].bytes)
        live.model.liveSortInterval = .zero
        try await live.send(grown)
        #expect(live.model.liveFolders.map(\.name) == ["media", "project", "repo"])
    }

    @Test func openingEarlyEntersTheFolderAndReadsItFirst() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        live.model.openChart()
        #expect(live.model.screen == .start)
        try await live.send()
        let project = try live.id("project")
        live.model.openChart(project)
        await live.model.layoutTask?.value
        #expect(live.model.screen == .browser && live.model.navigation.current == project)
        #expect(live.model.map.node == project && live.model.scanning != nil && !live.model.isComplete)
        #expect(live.fake.control?.priority == project)
        let modules = try live.id("node_modules", under: project)
        live.model.enter(modules)
        #expect(live.fake.control?.priority == modules)
        live.model.goUp()
        #expect(live.fake.control?.priority == project)
        live.model.goUp()
        #expect(live.fake.control?.priority == nil)
        live.model.enter(project)
        live.model.showStart()
        #expect(live.model.screen == .start && live.model.scanning != nil && live.fake.control?.priority == nil)
    }

    @Test func theChartStaysWhereItIsWhenTheScanEnds() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        let project = try live.id("project")
        live.model.openChart(project)
        live.model.viewMode = .bars
        let modules = try live.id("node_modules", under: project)
        live.model.selection = modules
        #expect(live.model.map.problems.isEmpty && live.model.map.verdicts.isEmpty)
        await live.finish()
        #expect(live.model.screen == .browser && live.model.navigation.current == project)
        #expect(live.model.selection == modules && live.model.viewMode == .bars)
        #expect(live.model.isComplete && live.model.scanning == nil && live.model.liveFolders.isEmpty)
        #expect(live.model.map.problems.map(\.id) == [modules])
    }

    @Test func goingHomeKeepsTheScanAndTheChartOpensAgain() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        live.model.openChart(try live.id("project"))
        live.model.showStart()
        try await live.send(finished: [live.id("repo")])
        #expect(live.model.liveFolders.first { $0.name == "repo" }?.isFinished == true)
        live.model.openChart()
        #expect(live.model.screen == .browser && live.model.navigation.current == 0)
        #expect(live.fake.scans == 1)
    }

    @Test func anUntouchedScanOpensTheChartWhenItEnds() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        await live.finish()
        #expect(live.model.screen == .browser && live.model.navigation.current == 0)
    }

    @Test func someoneWhoWentHomeIsNotPulledAway() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        let project = try live.id("project")
        live.model.openChart(project)
        live.model.showStart()
        await live.finish()
        #expect(live.model.screen == .start && live.model.finishedScan == live.fixture.root)
        live.model.showResults()
        await live.model.layoutTask?.value
        #expect(live.model.screen == .browser && live.model.map.node == project)
        #expect(!live.model.map.problems.isEmpty)
    }

    @Test func cancellingFromTheChartDiscardsWhatWasRead() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        live.model.openChart(try live.id("project"))
        let task = live.model.scanTask
        live.model.cancelScan()
        live.fake.send(live.snapshot, complete: true)
        await task?.value
        #expect(live.model.screen == .start && live.model.scanning == nil && live.model.snapshot == nil)
        #expect(live.model.navigation.current == 0 && live.model.map.info == nil)
        #expect(live.model.finishedScan == nil && live.model.liveFolders.isEmpty)
    }

    @Test func aFailureOnTheChartReturnsToTheStartScreen() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        live.model.openChart()
        live.fake.fail()
        await live.model.scanTask?.value
        #expect(live.model.screen == .start && live.model.snapshot == nil && live.model.scanError != nil)
    }

    @Test func refreshesAreSpacedAndKeepTheSelectionAndHover() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        live.model.openChart()
        await live.model.layoutTask?.value
        live.model.liveRefresh = .seconds(3600)
        let media = try live.id("media")
        live.model.selection = media
        live.model.hovered = "\(media)"
        let before = live.model.map.info?.bytes ?? 0
        let grown = try await live.grown()
        try await live.send(grown)
        #expect(live.model.map.info?.bytes == before && live.model.scanning?.bytes != before)
        live.model.liveRefresh = .zero
        try await live.send(grown)
        #expect((live.model.map.info?.bytes ?? 0) > before)
        #expect(live.model.selection == media && live.model.hovered == "\(media)")
    }

    @Test func unfinishedFoldersAreMarkedAsPartial() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        let (media, project) = (try live.id("media"), try live.id("project"))
        try await live.send(finished: [media])
        live.model.openChart()
        #expect(live.model.isPartial(0) && live.model.isPartial(project) && !live.model.isPartial(media))
        #expect(live.model.isPartial(try live.id("node_modules", under: project)))
        #expect(live.model.space == nil)
        await live.finish()
        #expect(!live.model.isPartial(0) && !live.model.isPartial(project))
    }
}

@Suite @MainActor struct LiveScanSafetyTests {
    @Test func nothingCanBeRemovedCollectedOrSentBeforeTheScanEnds() async throws {
        let live = try await Live()
        defer { live.fixture.remove() }
        try await live.send()
        live.model.openChart()
        await live.model.layoutTask?.value
        let model = live.model
        let media = try live.id("media")
        let task = model.scanTask
        model.collect(media)
        model.selection = media
        #expect(!model.canCollectSelected)
        model.collectSelected()
        await model.moveToTrash([media], announce: true)
        model.reviewSuggestions([media])
        model.openReview()
        await model.confirmRemoval()
        await model.moveReviewedToTrash()
        #expect(model.collector.collection.items.isEmpty && model.collector.suggested == nil)
        #expect(model.collector.stage == .idle && model.removal.records.isEmpty && model.removal.errors.isEmpty)
        #expect(model.refusal(for: media) == AppModel.unavailableReason)
        #expect(model.dragProvider(for: media).registeredTypeIdentifiers.isEmpty)
        model.chat.isOpen = false
        model.askAbout(media)
        #expect(model.target == 0 && !model.chat.isOpen)
        model.send("What is this?")
        model.draft("What is this?").map(model.send)
        model.analyze(media)
        #expect(model.ask.turns.isEmpty && !model.ask.isRunning)
        model.rescan()
        model.showApplications()
        model.showResults()
        #expect(live.fake.scans == 1 && model.scanTask == task && model.screen == .browser)
        #expect(model.finishedScan == nil && model.finishedRow == nil)
        #expect(FileManager.default.fileExists(atPath: live.fixture.root.appendingPathComponent("media").path))
        await live.finish()
        #expect(!model.dragProvider(for: media).registeredTypeIdentifiers.isEmpty)
        model.collect(media)
        #expect(model.collector.contains(media))
    }
}
