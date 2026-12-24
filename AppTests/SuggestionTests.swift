import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

private func answer(_ paths: [String]) -> String {
    let entries = paths.map { "{\"path\":\"\($0)\",\"reason\":\"rebuilt\"}" }.joined(separator: ",")
    return "Verdict: Safe\n\nRemove these.\n\n```disklyzer-remove\n[\(entries)]\n```"
}

private let suggested = ["project/node_modules", "media", "repo", "project", "nowhere/x", "Media"]

private final class Prompts: @unchecked Sendable {
    var sent: [String] = []
}

/// A scanned fixture whose root has just been asked about, with an answer listing `paths`.
@MainActor private func asked(
    _ fixture: Fixture, _ paths: [String] = suggested, prompts: Prompts = Prompts(),
    cleaner: Cleaner = Cleaner(trash: { _ in })
) async -> AppModel {
    let text = answer(paths)
    let run: AskFunction = { _, prompt, _ in
        prompts.sent.append(prompt)
        return AsyncThrowingStream { continuation in
            continuation.yield(.text(text))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
    let store = UserDefaults(suiteName: "disklyzer-suggest-tests-\(UUID().uuidString)")!
    let model = AppModel(ask: run, cleaner: cleaner, defaults: store)
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    model.send("what can go?")
    await model.ask.task?.value
    return model
}

@MainActor private func list(_ model: AppModel) throws -> SuggestionList {
    try #require(model.ask.turns[model.target]?.last?.suggestions)
}

@MainActor private func item(_ path: String, _ model: AppModel) throws -> SuggestedItem {
    try #require(try list(model).items.first { $0.path == path })
}

@Suite @MainActor struct AppSuggestionTests {
    @Test func resolvesExactNamesAndCountsTheRest() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let found = try list(model)
        #expect(found.items.map(\.path) == ["project/node_modules", "media", "repo", "project"])
        #expect(found.missing == 2)
        #expect(try item("project/node_modules", model).name == "node_modules")
        #expect(try item("project/node_modules", model).verdict == .safe)
        #expect(try item("media", model).verdict == nil)
        #expect(model.ask.turns[0]?.last?.shownAnswer == "Remove these.")
    }

    @Test func protectedItemsAreRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture, ["repo", "."])
        #expect(model.state(of: try item("repo", model)) == .refused(CollectRefusal.protected.errorDescription!))
        #expect(model.state(of: try item(".", model)) == .refused(CollectRefusal.scanRoot.errorDescription!))
        model.reviewSuggestions(try list(model).items.map(\.id))
        #expect(model.collector.stage == .idle)
    }

    @Test func deleteOnlyOpensReview() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        #expect(model.collector.stage == .idle && model.collector.collection.items.isEmpty)
        let media = try item("media", model)
        model.reviewSuggestions([media.id])
        #expect(model.collector.stage == .review)
        #expect(model.collector.reviewed.items.map(\.id) == [media.id])
        #expect(model.collector.collection.items.isEmpty)
        #expect(model.state(of: media) == .available)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("media/movie.bin").path))
    }

    @Test func theCollectorSurvivesCancelAndCompletion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, modules) = (try item("media", model), try item("project/node_modules", model))
        model.collect(media.id)
        model.reviewSuggestions([modules.id])
        model.collector.drop(modules.id)
        #expect(model.collector.stage == .idle)
        #expect(model.collector.collection.items.map(\.id) == [media.id])
        model.reviewSuggestions([modules.id])
        model.collector.close()
        #expect(model.collector.reviewed.items.map(\.id) == [media.id])
        model.reviewSuggestions([modules.id])
        model.collector.request(.trash)
        await model.confirmRemoval()
        model.collector.close()
        #expect(model.collector.collection.items.map(\.id) == [media.id])
        #expect(model.state(of: modules) == .trashed)
        #expect(model.state(of: media) == .available)
    }

    @Test func nestedSuggestionsCountOnceAndGoTogether() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let items = try list(model).items
        let project = try item("project", model)
        #expect(model.removableBytes(items) == project.bytes + (try item("media", model)).bytes)
        model.collect((try item("project/node_modules", model)).id)
        model.reviewSuggestions(items.map(\.id))
        #expect(model.collector.reviewed.items.count == 2)
        model.collector.request(.permanent)
        await model.confirmRemoval()
        #expect(model.state(of: project) == .deleted)
        #expect(model.state(of: try item("project/node_modules", model)) == .deleted)
        #expect(model.collector.collection.items.isEmpty)
    }

    @Test func aFailureShowsItsErrorAndOtherRemovalsReadRemoved() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        struct Refused: LocalizedError { var errorDescription: String? { "Trash said no." } }
        let model = await asked(fixture, cleaner: Cleaner(trash: { _ in throw Refused() }))
        let media = try item("media", model)
        model.reviewSuggestions([media.id])
        model.collector.request(.trash)
        await model.confirmRemoval()
        #expect(model.state(of: media) == .failed("Trash said no."))
        let gone = SuggestedItem(id: 9999, trail: [0, 9999], name: "x", path: "x", reason: "", bytes: 1, verdict: nil)
        #expect(model.state(of: gone) == .removed)
    }

    @Test func rescanningForgetsSuggestionsAndOutcomes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let media = try item("media", model)
        model.reviewSuggestions([media.id])
        model.collector.request(.trash)
        await model.confirmRemoval()
        model.collector.close()
        model.rescan()
        #expect(model.ask.turns.isEmpty && model.removals.isEmpty)
    }

    @Test func deletingTheAskedItemKeepsItsConversation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, project) = (try item("media", model), try item("project", model))
        model.askAbout(media.id)
        model.reviewSuggestions([media.id])
        model.collector.request(.trash)
        await model.confirmRemoval()
        #expect(model.target == media.id && model.departedTarget?.name == "media")
        model.enter(project.id)
        #expect(model.departedTarget == nil && model.target == model.navigation.current)
    }

    @Test func showingARowKeepsTheChat() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let modules = try item("project/node_modules", model)
        model.reveal(modules.id)
        #expect(model.navigation.current == (try item("project", model)).id)
        #expect(model.selection == modules.id && model.target == 0)
        #expect(model.collector.collection.items.isEmpty)
    }

    @Test func followUpHistoryHasNoBlock() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let prompts = Prompts()
        let model = await asked(fixture, prompts: prompts)
        model.send("and then?")
        await model.ask.task?.value
        let history = try #require(prompts.sent.last?.components(separatedBy: "<history_data>").last)
        #expect(history.contains("Remove these.") && !history.contains("disklyzer-remove"))
        #expect(!history.contains("rebuilt"))
    }

    @Test func factsListFlaggedFoldersByRelativePath() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let prompts = Prompts()
        _ = await asked(fixture, prompts: prompts)
        let prompt = try #require(prompts.sent.first)
        #expect(prompt.contains("\"flaggedFolders\""))
        #expect(prompt.contains("\"path\" : \"project/node_modules\""))
    }
}
