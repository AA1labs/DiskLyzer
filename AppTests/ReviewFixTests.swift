import DiskEngine
import DiskInsight
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

/// Records what would have been sent to a CLI.
private final class Sent: Sendable {
    private let store = Mutex<[(Provider, String, URL?)]>([])
    var all: [(Provider, String, URL?)] { store.withLock { $0 } }

    func ask(_ answer: String = "Verdict: Safe\n\nBody", finishing: Bool = true) -> AskFunction {
        { provider, prompt, folder in
            self.store.withLock { $0.append((provider, prompt, folder)) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text(answer))
                guard finishing else { return }
                continuation.yield(.finished)
                continuation.finish()
            }
        }
    }
}

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!
}

@MainActor private func scanned(_ fixture: Fixture, sent: Sent = Sent(), ask: AskFunction? = nil,
                                cleaner: Cleaner = Cleaner(trash: { _ in })) async -> AppModel {
    let model = AppModel(ask: ask ?? sent.ask(), cleaner: cleaner, defaults: freshDefaults())
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    return model
}

@MainActor private func node(_ name: String, in model: AppModel) -> NodeID {
    model.snapshot!.children(of: 0).first { $0.name == name }!.id
}

@Suite @MainActor struct ReviewFixTests {
    @Test func historyStaysWithItsProvider() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sent = Sent()
        let model = await scanned(fixture, sent: sent, ask: sent.ask("Verdict: Safe\nSECRET-FROM-CLAUDE"))
        model.send("claude question")
        await model.ask.task?.value
        model.ask.provider = .codex
        model.send("codex question")
        model.ask.giveCodexConsent()
        await model.ask.task?.value
        let codex = try #require(sent.all.last)
        #expect(codex.0 == .codex)
        #expect(!codex.1.contains("SECRET-FROM-CLAUDE") && !codex.1.contains("claude question"))
        model.ask.provider = .claude
        #expect(model.prompt(for: "next").contains("SECRET-FROM-CLAUDE"))
    }

    @Test func thePreviewedTextAndItemAreWhatIsSent() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sent = Sent()
        let model = await scanned(fixture, sent: sent)
        let media = node("media", in: model)
        model.askAbout(media)
        let draft = try #require(model.draft("preview me"))
        model.askAbout(node("project", in: model))
        model.send(draft)
        await model.ask.task?.value
        #expect(sent.all.map(\.1) == [draft.prompt])
        #expect(model.ask.turns[media]?.count == 1)
        model.rescan()
        await model.scanTask?.value
        model.send(draft)
        #expect(sent.all.count == 1)
    }

    @Test func lookingInsideNeedsTheScannedFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sent = Sent()
        let model = await scanned(fixture, sent: sent)
        let media = node("media", in: model)
        model.askAbout(media)
        model.send("look", lookInside: true)
        await model.ask.task?.value
        #expect(sent.all.last?.2?.lastPathComponent == "media")

        let folder = fixture.root.appendingPathComponent("media")
        let moved = fixture.root.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
        model.send("look again", lookInside: true)
        #expect(sent.all.count == 1)
        #expect(model.ask.turns[media]?.last?.error == AskModel.changedFolder)

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        model.send("and again", lookInside: true)
        #expect(sent.all.count == 1)
    }

    @Test func pathsShowControlAndDirectionCharacters() {
        #expect(DisplayText.escaped("/a/x\u{202E}gpj.exe\n\t\u{7}") == "/a/x\\u{202E}gpj.exe\\n\\t\\u{7}")
        #expect(DisplayText.escaped("/a/plain name 👩‍💻 é") == "/a/plain name 👩‍💻 é")
    }

    @Test func sizesHaveAtMostOneDecimal() {
        let english = Locale(identifier: "en_US")
        #expect(Format.bytes(0, locale: english) == "0 bytes")
        #expect(Format.bytes(999, locale: english) == "999 bytes")
        #expect(Format.bytes(1000, locale: english) == "1 KB")
        #expect(Format.bytes(999_990, locale: english) == "1 MB")
        #expect(Format.bytes(90_930_000_000, locale: english) == "90.9 GB")
    }

    @Test func theRepeatedVerdictLineIsNotShown() {
        var turn = Turn(provider: .claude, question: "q")
        turn.answer = "Verdict: Safe\n\nRebuilt by npm."
        #expect(turn.shownAnswer == "Rebuilt by npm.")
        turn.answer = "No verdict here\nmore"
        #expect(turn.shownAnswer == turn.answer)
    }

    @Test func collectSelectedOnlyCollects() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        #expect(!model.canCollectSelected)
        model.selection = node("media", in: model)
        #expect(model.canCollectSelected)
        model.collectSelected()
        #expect(model.collector.collection.items.count == 1 && model.collector.stage == .idle)
        model.isTyping = true
        #expect(!model.canCollectSelected)
        model.enter(node("project", in: model))
        #expect(model.selection == nil)
    }

    @Test func aNewLayoutClearsTheHover() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        model.hovered = "1"
        model.refreshLayout()
        await model.layoutTask?.value
        #expect(model.hovered == nil && model.map.isComplete)
    }

    @Test func quittingWaitsForARemoval() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture, cleaner: Cleaner(trash: { _ in Thread.sleep(forTimeInterval: 0.4) }))
        #expect(!model.hasUnfinishedWork)
        model.collect(node("media", in: model))
        model.collector.openReview()
        model.collector.request(.trash)
        let removal = Task { await model.confirmRemoval() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.hasUnfinishedWork)
        await model.finishBeforeQuitting()
        #expect(model.collector.stage == .results)
        await removal.value
    }

    @Test func quittingCancelsARunningQuestion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let sent = Sent()
        let model = await scanned(fixture, ask: sent.ask(finishing: false))
        model.send("q")
        #expect(model.hasUnfinishedWork)
        await model.finishBeforeQuitting()
        await model.ask.task?.value
        #expect(!model.ask.isRunning)
    }

    @Test func consentNamesWhatTheSandboxDoesNotCover() {
        #expect(AskModel.codexWarning.contains("outside the read-only sandbox"))
    }
}

extension ReviewFixTests {
    @Test func aFinishedScanIsNotWaiting() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        model.skipWaiting()
        #expect(model.waitingOn == nil && model.isComplete)
    }

    @Test func severalItemsLeaveTheTreeTogether() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await scanned(fixture)
        let (media, project) = (node("media", in: model), node("project", in: model))
        model.collect(media)
        model.collect(project)
        model.collector.openReview()
        model.collector.request(.trash)
        await model.confirmRemoval()
        #expect(model.snapshot?.info(media) == nil && model.snapshot?.info(project) == nil)
        #expect(model.map.children.map(\.name) == ["repo"])
    }
}
