import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

/// A temporary tree outside `/private`, where everything is protected. Removed by each test.
struct Fixture {
    let root: URL

    static let besideTheTests = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()

    init(in parent: URL = Fixture.besideTheTests) throws {
        root = parent.appendingPathComponent("uifixture-test-\(UUID().uuidString)")
        try write("project/package.json", bytes: 100)
        try write("project/node_modules/lib/big.bin", bytes: 3_000_000)
        try write("media/movie.bin", bytes: 2_000_000)
        try write("repo/.git/HEAD", bytes: 20)
        try write("repo/data.bin", bytes: 1_500_000)
    }

    func write(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0) }).write(to: url)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

private func answering(_ text: String) -> AskFunction {
    { _, _, _, _ in
        AsyncThrowingStream { continuation in
            continuation.yield(.text(text))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
}

private func defaults() -> UserDefaults {
    let name = "disklyzer-tests-\(UUID().uuidString)"
    let store = UserDefaults(suiteName: name)!
    store.removePersistentDomain(forName: name)
    return store
}

@MainActor private func scanned(_ fixture: Fixture, ask: @escaping AskFunction = answering(""),
                                cleaner: Cleaner = Cleaner(trash: { _ in nil })) async -> AppModel {
    let model = AppModel(ask: ask, cleaner: cleaner, defaults: defaults())
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    return model
}

@MainActor private func node(_ name: String, in model: AppModel, under parent: NodeID = 0) -> NodeID {
    model.snapshot!.children(of: parent).first { $0.name == name }!.id
}

@Suite struct NavigationTests {
    @Test func enterUpBackForward() {
        let start = Navigation()
        let deep = start.entering(1).entering(2)
        #expect(deep.current == 2 && deep.backStack == [0, 1])
        #expect(deep.entering(2) == deep)
        let up = deep.goingUp(parent: 1)
        #expect(up.current == 1)
        #expect(start.goingUp(parent: nil) == start)
        #expect(up.goingBack().current == 2)
        #expect(deep.goingBack().goingForward() == deep)
        #expect(deep.goingBack().entering(5).forwardStack.isEmpty)
        #expect(start.goingBack() == start && start.goingForward() == start)
    }

    @Test func recoversWhenTheCurrentNodeIsRemoved() {
        let navigation = Navigation().entering(1).entering(2).entering(3).goingBack()
        let recovered = navigation.recovering(trail: [0, 1, 2], isAlive: { $0 < 2 })
        #expect(recovered.current == 1)
        #expect(recovered.backStack == [0])
        #expect(recovered.forwardStack.isEmpty)
    }
}

@Suite @MainActor struct ModelTests {
    @Test func adapterFeedsTheMap() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let snapshot = try #require(model.snapshot)
        let source = SnapshotSource(snapshot: snapshot)
        #expect(source.mapBytes(of: 0) == snapshot.info(0)?.bytes)
        #expect(source.mapBytes(of: 9999) == 0)
        let kids = source.mapChildren(of: 0)
        #expect(kids.map(\.id) == snapshot.children(of: 0).map(\.id))
        #expect(kids.allSatisfy { $0.isFolder })
        #expect(model.isComplete && !model.map.layout.blocks.isEmpty)
        let flagged = node("node_modules", in: model, under: node("project", in: model))
        #expect(model.map.verdicts["\(flagged)"] == .safe)
        #expect(model.map.problems.map(\.id) == [flagged])
        #expect(model.breadcrumb.count == 1)
        model.enter(node("project", in: model))
        await model.layoutTask?.value
        #expect(model.breadcrumb.count == 2 && model.map.node == model.navigation.current)
        model.goUp()
        #expect(model.navigation.current == 0)
    }

    @Test func codexNeedsConsentOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, ask: answering("Verdict: Keep"))
        model.ask.provider = .codex
        model.send("What is this?")
        #expect(model.ask.needsCodexConsent && model.ask.turns.isEmpty)
        model.ask.declineCodexConsent()
        #expect(!model.ask.needsCodexConsent && !model.ask.hasCodexConsent && model.ask.turns.isEmpty)
        model.send("What is this?")
        model.ask.giveCodexConsent()
        await model.ask.task?.value
        #expect(model.ask.turns[0]?.first?.answer == "Verdict: Keep")
        model.send("And now?")
        #expect(!model.ask.needsCodexConsent)
        await model.ask.task?.value
        model.ask.resetCodexConsent()
        model.send("Again?")
        #expect(model.ask.needsCodexConsent)
    }

    @Test func anAnswerNeverChangesVerdictOrCollector() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, ask: answering("Verdict: Safe\nDelete it."))
        let repo = node("repo", in: model)
        model.askAbout(repo)
        model.send("Is it safe?")
        await model.ask.task?.value
        #expect(model.ask.turns[repo]?.first?.opinion == .safe)
        #expect(model.snapshot?.info(repo)?.assessment?.verdict == .keep)
        #expect(model.collector.collection.items.isEmpty)
        model.collect(repo)
        #expect(model.collector.collection.items.isEmpty)
        #expect(model.collector.refusal == CollectRefusal.protected.errorDescription)
    }

    @Test func failuresKeepPartialAnswers() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, ask: { _, _, _, _ in
            AsyncThrowingStream { continuation in
                continuation.yield(.text("part"))
                continuation.finish(throwing: AssistantError.timedOut)
            }
        })
        model.send("q")
        await model.ask.task?.value
        let turn = try #require(model.ask.turns[0]?.first)
        #expect(turn.answer == "part" && turn.error != nil && !turn.isRunning)
        #expect(model.prompt(for: "next").hasSuffix("next"))
    }

    @Test func removalUpdatesTheTreeAndNavigation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let project = node("project", in: model)
        let modules = node("node_modules", in: model, under: project)
        let before = model.snapshot!.info(0)!.bytes
        model.enter(project)
        model.enter(modules)
        model.collect(modules)
        #expect(model.collector.collection.items.count == 1)
        model.collector.openReview()
        await model.moveReviewedToTrash()
        #expect(model.collector.stage == .results)
        #expect(model.collector.collection.items.isEmpty)
        #expect(model.snapshot!.info(modules) == nil && model.snapshot!.info(0)!.bytes < before)
        #expect(model.navigation.current == project)
    }

    @Test func permanentDeleteNeedsItsOwnStageAndCountsCautions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, cleaner: Cleaner(trash: { _ in Issue.record("Trash used"); return nil }))
        let media = node("media", in: model)
        model.collect(media)
        model.collector.openReview()
        #expect(model.collector.unrecognisedCount == 1 && model.collector.checkFirstCount == 0)
        model.collector.requestPermanent()
        #expect(model.collector.stage == .confirmPermanent)
        model.collector.back()
        #expect(model.collector.stage == .review)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("media").path))
        await model.confirmRemoval()
        #expect(model.collector.stage == .review)
        model.collector.requestPermanent()
        await model.confirmRemoval()
        #expect(model.collector.results.first?.error == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("media").path))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DISKLYZER_REAL_TRASH"] == "1"))
    func systemTrashMovesAFixtureFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, cleaner: Cleaner())
        model.removal.settle = .zero
        let media = node("media", in: model)
        let movie = fixture.root.appendingPathComponent("media/movie.bin")
        await model.moveToTrash([media])
        #expect(model.removal.errors[media] == nil && !FileManager.default.fileExists(atPath: movie.path))
        #expect(model.removal.records[media]?.trashed != nil)
        await model.undo([media])
        #expect(model.removal.errors[media] == nil, "\(model.removal.records[media]?.trashed?.path ?? "")")
        #expect(FileManager.default.fileExists(atPath: movie.path))
    }

    @Test func theTreeCannotBeReplacedDuringARemoval() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, cleaner: Cleaner(trash: { _ in Thread.sleep(forTimeInterval: 0.4); return nil }))
        model.collect(node("media", in: model))
        model.collector.openReview()
        let removal = Task { await model.moveReviewedToTrash() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.collector.stage == .removing)
        model.rescan()
        model.showStart()
        #expect(model.snapshot != nil && model.screen == .browser)
        await removal.value
        #expect(model.collector.stage == .results)
    }

    @Test func volumeFillAndHiddenSpace() {
        let volume = VolumeInfo.mounted().first!
        let space = VolumeSpace(volume: volume, scanned: 0)
        #expect(space.hidden == volume.total - volume.free)
        #expect(VolumeSpace(volume: volume, scanned: volume.total * 2).hidden == 0)
        #expect(space.fill > 0 && space.fill <= 1)
    }
}
