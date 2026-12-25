import DiskEngine
import DiskInsight
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

/// Records prompts and never finishes an answer unless told to. No CLI is run.
private final class FakeAssistant: Sendable {
    private let store = Mutex<[(prompt: String, folder: URL?)]>([])
    var sent: [(prompt: String, folder: URL?)] { store.withLock { $0 } }

    func ask(finishing: Bool) -> AskFunction {
        { _, prompt, folder, _ in
            self.store.withLock { $0.append((prompt, folder)) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text("Verdict: Safe\n[[remove: .]]"))
                guard finishing else { return }
                continuation.yield(.finished)
                continuation.finish()
            }
        }
    }
}

@MainActor private func scanned(_ fixture: Fixture, _ fake: FakeAssistant = FakeAssistant(),
                                finishing: Bool = true) async -> AppModel {
    let defaults = UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!
    let model = AppModel(ask: fake.ask(finishing: finishing), cleaner: Cleaner(trash: { _ in nil }),
                         defaults: defaults)
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    model.tab = .toFree
    return model
}

@MainActor private func problem(_ suffix: String, in model: AppModel) throws -> NodeID {
    try #require(model.map.problems.first { model.snapshot?.path(of: $0.id)?.hasSuffix(suffix) == true }).id
}

private func twoProjects() throws -> Fixture {
    let fixture = try Fixture()
    try fixture.write("other/package.json", bytes: 10)
    try fixture.write("other/node_modules/x.bin", bytes: 1_200_000)
    return fixture
}

@Suite @MainActor struct ProblemTests {
    @Test func selectionExpandsOneRowAndAClickTogglesIt() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let first = try problem("project/node_modules", in: model)
        let second = try problem("other/node_modules", in: model)
        #expect(model.expandedProblem == nil)
        model.selection = first
        #expect(model.expandedProblem?.item.id == first)
        model.toggleProblem(first)
        #expect(model.expandedProblem == nil)
        model.toggleProblem(first)
        #expect(model.expandedProblem?.item.id == first)
        // The arrow keys change the selection.
        model.selection = second
        #expect(model.expandedProblem?.item.id == second)
        model.tab = .all
        #expect(model.expandedProblem == nil)
        model.selection = first
        #expect(model.expandedProblem == nil)
    }

    @Test func selectingNeverSends() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let fake = FakeAssistant()
        let model = await scanned(fixture, fake)
        let first = try problem("project/node_modules", in: model)
        model.chat.isOpen = false
        model.selection = first
        model.toggleProblem(first)
        model.toggleProblem(first)
        #expect(fake.sent.isEmpty && model.ask.turns.isEmpty && !model.chat.isOpen && model.target == 0)
    }

    @Test func analyzeAsksAboutTheItemNotTheFolder() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let fake = FakeAssistant()
        let model = await scanned(fixture, fake)
        let item = try problem("project/node_modules", in: model)
        model.chat.isOpen = false
        model.selection = item
        model.analyze(item)
        await model.ask.task?.value
        let sent = try #require(fake.sent.first)
        #expect(model.chat.isOpen && model.target == item && model.navigation.current == 0)
        #expect(model.ask.turns[item]?.first?.question == AppModel.analysisQuestion)
        #expect(sent.prompt.hasSuffix(AppModel.analysisQuestion) && sent.folder == nil)
        #expect(sent.prompt.contains(Category.node.reason))
        // Names and sizes only, never contents.
        #expect(sent.prompt.contains("big.bin") || sent.prompt.contains("lib"))
        // "." names the item asked about.
        let rows = try #require(model.ask.turns[item]?.first?.suggestions?.items)
        #expect(rows.map(\.id) == [item])
        #expect(model.rowState(rows[0]) == .available)
    }

    @Test func lookingInsideOnlyWhenTickedForThatItem() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let fake = FakeAssistant()
        let model = await scanned(fixture, fake)
        let first = try problem("project/node_modules", in: model)
        let second = try problem("other/node_modules", in: model)
        model.askAbout(first)
        model.looksInside = true
        model.analyze(first)
        await model.ask.task?.value
        #expect(fake.sent.last?.folder != nil)
        model.analyze(second)
        await model.ask.task?.value
        #expect(fake.sent.last?.folder == nil && !model.looksInside)
    }

    @Test func nothingIsCancelledOrQueuedWhileAnAnswerRuns() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let fake = FakeAssistant()
        let model = await scanned(fixture, fake, finishing: false)
        let first = try problem("project/node_modules", in: model)
        let second = try problem("other/node_modules", in: model)
        model.analyze(first)
        #expect(model.ask.isRunning)
        model.analyze(second)
        #expect(fake.sent.count == 1 && model.target == first && model.ask.turns[second] == nil)
        model.ask.cancel()
        await model.ask.task?.value
    }

    @Test func codexStillNeedsConsent() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let fake = FakeAssistant()
        let model = await scanned(fixture, fake)
        model.ask.provider = .codex
        model.analyze(try problem("project/node_modules", in: model))
        #expect(model.ask.needsCodexConsent && fake.sent.isEmpty)
    }

    @Test func aProtectedItemIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let repo = try #require(model.snapshot?.children(of: 0).first { $0.name == "repo" }?.id)
        model.selection = repo
        let item = try #require(model.expandedProblem?.item)
        #expect(model.rowState(item) == .refused(CollectRefusal.protected.errorDescription!))
    }

    @Test func aTrashedRowStaysExpandedWithUndo() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        model.removal.settle = .zero
        let item = try problem("project/node_modules", in: model)
        model.selection = item
        await model.moveToTrash([item])
        #expect(model.snapshot?.info(item) == nil)
        #expect(model.problemRows.map(\.id).contains(item))
        #expect(model.expandedProblem?.item.id == item)
        model.toggleProblem(item)
        #expect(!model.problemRows.map(\.id).contains(item))
    }

    @Test func sameNamesGetTellingLocations() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let first = try problem("project/node_modules", in: model)
        let second = try problem("other/node_modules", in: model)
        #expect(model.map.locations[first] == "project")
        #expect(model.map.locations[second] == "other")
    }

    @Test func locationsGrowUntilTheyDiffer() {
        let found = ShortLocation.all([
            (1, ["root", "a", "web", "node_modules"]),
            (2, ["root", "b", "web", "node_modules"]),
            (3, ["root", "c", "target"]),
        ])
        #expect(found == [1: "a/web", 2: "b/web", 3: "c"])
    }

    @Test func showInChartEntersAFolder() async throws {
        let fixture = try twoProjects()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let item = try problem("project/node_modules", in: model)
        model.showInChart(item)
        #expect(model.navigation.current == item)
    }
}
