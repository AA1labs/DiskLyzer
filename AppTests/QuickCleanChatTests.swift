import DiskEngine
import DiskInsight
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

/// Keeps what a fake CLI was sent and answers with a fixed text.
private final class FakeCLI: Sendable {
    let prompts = Mutex<[String]>([])
    let folders = Mutex<[URL?]>([])

    var ask: AskFunction {
        { [self] _, prompt, folder, _ in
            prompts.withLock { $0.append(prompt) }
            folders.withLock { $0.append(folder) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text("Remove all of it.\n[[remove: .npm]]\n"))
                continuation.yield(.finished)
                continuation.finish()
            }
        }
    }
}

@MainActor private func opened(_ sample: SampleHome, _ cli: FakeCLI) async -> AppModel {
    let store = UserDefaults(suiteName: "disklyzer-chat-\(UUID().uuidString)")!
    let app = AppModel(ask: cli.ask, defaults: store, quick: sample.model())
    app.showQuickClean()
    await app.quick.task?.value
    return app
}

@Suite @MainActor struct QuickCleanChatTests {
    @Test func openingSendsNothingAndAllSuggestionsGoWithoutHomeOrUser() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let cli = FakeCLI()
        let app = await opened(sample, cli)
        sample.read([12_000_000_000])
        app.askQuick(about: nil)
        #expect(app.quick.chatOpen && cli.prompts.withLock { $0 }.isEmpty)
        #expect(app.quickSubjectTitle == "All 4 suggestions")
        let draft = try #require(app.quickDraft("Which of these are safest to remove?"))
        #expect(cli.prompts.withLock { $0 }.isEmpty)
        app.sendQuick(draft)
        await app.ask.task?.value
        let prompt = try #require(cli.prompts.withLock { $0 }.first)
        for expected in ["npm cache", "Xcode build data", "com.example.app", "~/.npm/_cacache", "freeBytes"] {
            #expect(prompt.contains(expected), "\(expected)")
        }
        #expect(!prompt.contains(sample.home) && !prompt.contains(NSHomeDirectory()))
        #expect(!prompt.contains(NSUserName()))
        #expect(cli.folders.withLock { $0 } == [nil])
    }

    @Test func oneSuggestionIsAskedOnItsOwnAndAnAnswerChangesNothing() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let cli = FakeCLI()
        let app = await opened(sample, cli)
        let npm = row("npm cache", in: app.quick)
        let ticked = app.quick.selected.map(\.id)
        app.askQuick(about: npm)
        #expect(app.quickSubjectTitle == "npm cache" && !app.quick.looksInside)
        app.sendQuick(try #require(app.quickDraft("Is it safe to remove?")))
        await app.ask.task?.value
        let prompt = try #require(cli.prompts.withLock { $0 }.first)
        #expect(prompt.contains("npm cache") && !prompt.contains("Xcode build data"))
        #expect(app.quick.selected.map(\.id) == ticked && npm.item.category.verdict == .safe)
        let turn = try #require(app.ask.turns[app.quickNode]?.first)
        #expect(turn.suggestions == nil && !turn.shownAnswer.contains("[["))
        #expect(app.removal.records.isEmpty && sample.exists(".npm/_cacache"))
        app.quick.looksInside = true
        app.sendQuick(try #require(app.quickDraft("What is this?")))
        await app.ask.task?.value
        #expect(cli.folders.withLock { $0.last ?? nil }?.lastPathComponent == "_cacache")
        app.askQuick(about: nil)
        #expect(app.quickSubjectTitle == "All 4 suggestions" && !app.quick.looksInside)
    }

    @Test func thereIsNoQuestionWhileSearchingOrRemoving() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let store = UserDefaults(suiteName: "disklyzer-chat-\(UUID().uuidString)")!
        let app = AppModel(defaults: store, quick: sample.model(find: { _, _ in AsyncStream { _ in } }))
        app.showQuickClean()
        #expect(app.quickDraft("q") == nil)
        app.quick.stop()
    }
}

@Suite @MainActor struct QuickCleanProgressScreenTests {
    @Test func searchingEndsWithASummaryAndTwoAnnouncements() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = sample.model()
        model.open()
        await model.task?.value
        // The fixed places, two app caches and the Trash.
        let places = QuickClean.locationPaths.count + 3
        #expect(model.summary?.hasPrefix("Checked \(places) places in ") == true)
        #expect(model.foundBytes == (model.safeRows + model.cacheRows).reduce(0) { $0 + $1.item.bytes })
        #expect(sample.said.withLock { $0.count } == 2)
    }

    @Test func stoppingKeepsWhatWasFoundAndSaysSo() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = sample.model(find: { _, _ in
            AsyncStream { $0.yield(.trash(bytes: 5)) }
        })
        model.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.isFinding)
        model.stop()
        #expect(!model.isFinding && model.wasStopped && model.trash == .known(5))
        #expect(model.summary?.contains("incomplete") == true)
    }

    @Test func removingSaysWhichItemItIsOn() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let model = sample.model()
        model.open()
        await model.task?.value
        model.askToDelete()
        let seen = Mutex<[String]>([])
        sample.whenAsked { [weak model] in
            if let now = model?.removing { seen.withLock { $0.append(now.text) } }
        }
        await model.confirm()
        #expect(seen.withLock { $0 }.contains("Removing 2 of 2: npm cache"))
        #expect(model.removing == nil)
    }

    @Test func everyLocationIsDescribed() {
        for path in QuickClean.locationPaths {
            let guide = QuickCleanGuide.safe[path]
            #expect(guide != nil, "\(path)")
            #expect(guide.map { !$0.title.isEmpty && !$0.summary.isEmpty && !$0.removal.isEmpty } == true)
        }
        #expect(QuickCleanGuide.safe.count == QuickClean.locationPaths.count)
        #expect(QuickCleanGuide.safe["Library/Caches/ms-playwright"]?.removal.contains("npx playwright install")
                == true)
    }
}
