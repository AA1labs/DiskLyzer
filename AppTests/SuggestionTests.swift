import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

private let suggested = ["project/node_modules", "media", "repo", "project", "nowhere/x", "Media"]

private final class Prompts: @unchecked Sendable {
    var sent: [String] = []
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

/// A scanned fixture whose root has just been asked about, with an answer proposing `paths`.
@MainActor private func asked(
    _ fixture: Fixture, _ paths: [String] = suggested, prompts: Prompts = Prompts(), cleaner: Cleaner? = nil
) async -> AppModel {
    let text = "Verdict: Safe\n\nRemove these.\n" + paths.map { "[[remove: \($0)]]" }.joined(separator: "\n")
    let run: AskFunction = { _, prompt, _, _ in
        prompts.sent.append(prompt)
        return AsyncThrowingStream { continuation in
            continuation.yield(.text(text))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
    let store = UserDefaults(suiteName: "disklyzer-suggest-tests-\(UUID().uuidString)")!
    let model = AppModel(ask: run, cleaner: cleaner ?? fakeTrash(fixture), defaults: store)
    model.removal.settle = .zero
    model.scan(fixture.root)
    await model.scanTask?.value
    await model.layoutTask?.value
    model.send("what can go?")
    await model.ask.task?.value
    return model
}

@MainActor private func list(_ model: AppModel) throws -> SuggestionList {
    try #require(model.ask.turns[0]?.last?.suggestions)
}

@MainActor private func item(_ path: String, _ model: AppModel) throws -> SuggestedItem {
    try #require(try list(model).items.first { $0.path == path })
}

private func exists(_ fixture: Fixture, _ path: String) -> Bool {
    FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(path).path)
}

@MainActor private func sizes(_ model: AppModel) -> [UInt64] {
    let tree = model.snapshot!
    return [tree.info(0)!.bytes] + tree.children(of: 0).map(\.bytes) + [UInt64(tree.info(0)!.fileCount)]
}

@Suite @MainActor struct AppSuggestionTests {
    @Test func resolvesExactNamesAndCountsTheRest() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let found = try list(model)
        #expect(found.items.map(\.path) == ["project/node_modules", "media", "repo", "project"])
        #expect(found.rows.count == 6 && found.missing == 2)
        #expect(try item("project/node_modules", model).verdict == .safe)
        #expect(try item("media", model).verdict == nil)
        #expect(model.ask.turns[0]?.last?.shownAnswer == "Remove these.")
    }

    @Test func oneClickTrashesOnlyThatItem() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let media = try item("media", model)
        let turn = try #require(model.ask.turns[0]?.last?.id)
        await model.moveToTrash([media.id], turn: turn)
        #expect(!exists(fixture, "media"))
        #expect(exists(fixture, "project/node_modules/lib/big.bin") && exists(fixture, "repo/data.bin"))
        #expect(model.collector.stage == .idle && model.snapshot?.info(media.id) == nil)
        #expect(model.rowState(media) == .inTrash(canUndo: true))
        #expect(model.removal.reminder == .turn(turn) && model.removal.announced == nil)
    }

    @Test func protectedAndChangedItemsAreRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture, ["repo", ".", "media"])
        let (repo, root, media) = (try item("repo", model), try item(".", model), try item("media", model))
        #expect(model.rowState(repo) == .refused(CollectRefusal.protected.errorDescription!))
        #expect(model.rowState(root) == .refused(CollectRefusal.scanRoot.errorDescription!))
        await model.moveToTrash([repo.id, root.id])
        #expect(exists(fixture, "repo/data.bin") && model.removal.records.isEmpty)
        try FileManager.default.moveItem(at: fixture.root.appendingPathComponent("media"),
                                         to: fixture.root.appendingPathComponent("old-media"))
        try fixture.write("media/new.bin", bytes: 10)
        await model.moveToTrash([media.id])
        #expect(model.removal.errors[media.id]?.contains("changed since the scan") == true)
        #expect(model.rowState(media) == .available && exists(fixture, "media/new.bin"))
    }

    @Test func undoRestoresTheFileAndAllSizesInAnyOrder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, modules) = (try item("media", model), try item("project/node_modules", model))
        let before = sizes(model)
        await model.moveToTrash([media.id])
        await model.moveToTrash([modules.id])
        #expect(sizes(model) != before)
        await model.undo([media.id])
        #expect(exists(fixture, "media/movie.bin") && !exists(fixture, "project/node_modules"))
        #expect(model.rowState(media) == .available)
        await model.undo([modules.id])
        #expect(exists(fixture, "project/node_modules/lib/big.bin"))
        #expect(sizes(model) == before && model.removal.records.isEmpty)
    }

    @Test func nestedItemsWaitForTheirFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (project, modules) = (try item("project", model), try item("project/node_modules", model))
        let before = sizes(model)
        await model.moveToTrash([modules.id])
        await model.moveToTrash([project.id])
        #expect(model.rowState(modules) == .inTrash(canUndo: false))
        await model.undo([modules.id])
        #expect(!exists(fixture, "project"))
        await model.undoLast()
        #expect(exists(fixture, "project/package.json") && !exists(fixture, "project/node_modules"))
        #expect(model.rowState(modules) == .inTrash(canUndo: true))
        await model.undoLast()
        #expect(exists(fixture, "project/node_modules/lib/big.bin") && sizes(model) == before)
    }

    @Test func moveAllCountsNestedOnceAndUndoAllBringsItBack() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let items = try list(model).items
        let project = try item("project", model)
        #expect(model.removableBytes(items) == project.bytes + (try item("media", model)).bytes)
        let before = sizes(model)
        await model.moveToTrash(model.removable(items).map(\.id))
        #expect(!exists(fixture, "project") && !exists(fixture, "media") && exists(fixture, "repo"))
        #expect(model.rowState(try item("project/node_modules", model)) == .inTrash(canUndo: false))
        await model.undo(items.map(\.id))
        #expect(exists(fixture, "project/node_modules/lib/big.bin") && exists(fixture, "media/movie.bin"))
        #expect(sizes(model) == before)
    }

    @Test(arguments: ["taken", "emptied", "replaced"])
    func aFailedUndoOverwritesNothing(how: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let media = try item("media", model)
        await model.moveToTrash([media.id])
        let trashed = try #require(model.removal.records[media.id]?.trashed)
        if how == "taken" {
            try fixture.write("media/new.bin", bytes: 10)
        } else {
            try FileManager.default.moveItem(at: trashed, to: fixture.root.appendingPathComponent("aside"))
            if how == "replaced" { try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: false) }
        }
        await model.undo([media.id])
        #expect(model.removal.errors[media.id]?.isEmpty == false)
        #expect(model.rowState(media) == .inTrash(canUndo: how == "taken"))
        #expect(exists(fixture, "media/new.bin") == (how == "taken") && !exists(fixture, "media/movie.bin"))
    }

    @Test func anEmptiedTrashIsNoticedAndPermanentDeleteHasNoUndo() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, modules) = (try item("media", model), try item("project/node_modules", model))
        await model.moveToTrash([media.id])
        try FileManager.default.removeItem(at: try #require(model.removal.records[media.id]?.trashed))
        model.checkTrash()
        #expect(model.rowState(media) == .inTrash(canUndo: false))
        model.reviewSuggestions([modules.id])
        model.collector.requestPermanent()
        await model.confirmRemoval()
        #expect(model.rowState(modules) == .deleted && !model.canUndo(modules.id))
    }

    @Test func aSecondQuickClickDoesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let media = try item("media", model)
        model.removal.settle = .milliseconds(600)
        async let first: Void = model.moveToTrash([media.id])
        async let second: Void = model.moveToTrash([media.id])
        _ = await (first, second)
        #expect(model.removal.moves.count == 1)
        await model.undo([media.id])
        #expect(!exists(fixture, "media") && model.rowState(media) == .inTrash(canUndo: true))
        try await Task.sleep(for: .milliseconds(700))
        await model.undo([media.id])
        #expect(exists(fixture, "media/movie.bin"))
        await model.moveToTrash([media.id])
        #expect(exists(fixture, "media/movie.bin"))
    }

    @Test func theCollectorSurvives() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, modules) = (try item("media", model), try item("project/node_modules", model))
        model.collect(media.id)
        await model.moveToTrash([modules.id])
        #expect(model.collector.collection.items.map(\.id) == [media.id])
        model.reviewSuggestions([try item("project", model).id])
        model.collector.close()
        await model.undo([modules.id])
        #expect(model.collector.collection.items.map(\.id) == [media.id])
    }

    @Test func theMenuActionAnnouncesAndReviewMovesAtOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, modules) = (try item("media", model), try item("project/node_modules", model))
        await model.moveToTrash([media.id], announce: true)
        #expect(model.removal.announced == [media.id] && model.removal.reminder == .bar)
        model.collect(modules.id)
        #expect(model.removal.announced == nil)
        model.collector.openReview()
        await model.moveReviewedToTrash()
        #expect(model.collector.stage == .results && !exists(fixture, "project/node_modules"))
        await model.undo(model.collector.results.map(\.item.id))
        #expect(exists(fixture, "project/node_modules/lib/big.bin"))
    }

    @Test func rescanningForgetsSuggestionsAndOutcomes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        await model.moveToTrash([try item("media", model).id])
        model.rescan()
        #expect(model.ask.turns.isEmpty && model.removal.records.isEmpty)
    }

    @Test func trashingTheAskedItemKeepsItsConversation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let (media, project) = (try item("media", model), try item("project", model))
        model.askAbout(media.id)
        await model.moveToTrash([media.id])
        #expect(model.target == media.id && model.departedTarget?.name == "media")
        await model.undo([media.id])
        #expect(model.target == media.id && model.departedTarget == nil)
        model.enter(project.id)
        #expect(model.target == model.navigation.current)
    }

    @Test func showingARowKeepsTheChat() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = await asked(fixture)
        let modules = try item("project/node_modules", model)
        model.reveal(modules.id)
        #expect(model.navigation.current == (try item("project", model)).id)
        #expect(model.selection == modules.id && model.target == 0)
    }

    @Test func followUpHistoryAndFactsHoldNoMarkers() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let prompts = Prompts()
        let model = await asked(fixture, prompts: prompts)
        model.send("and then?")
        await model.ask.task?.value
        let history = try #require(prompts.sent.last?.components(separatedBy: "<history_data>").last)
        #expect(history.contains("Remove these.") && !history.contains("[[remove"))
        #expect(prompts.sent.first?.contains("\"path\" : \"project/node_modules\"") == true)
    }
}
