import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// Adds web caches of two apps, an unknown cache, an Apple cache and old logs to the made-up home.
private func places() throws -> SampleHome {
    let sample = try SampleHome()
    let support = "home/Library/Application Support"
    try sample.fixture.write("\(support)/Notion/Preferences", bytes: 10)
    for name in ["Cache", "Code Cache", "GPUCache"] {
        try sample.fixture.write("\(support)/Notion/\(name)/x", bytes: 10_500_000)
    }
    for name in ["SomethingOdd", "com.apple.thing"] {
        try sample.fixture.write("home/Library/Caches/\(name)/x", bytes: 10_500_000)
    }
    for name in ["Tool/a.log", "Tool/b.log", "Tool/sub/c.log"] {
        try sample.fixture.write("home/Library/Logs/\(name)", bytes: 5000)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -4e6)],
                                              ofItemAtPath: sample.home + "/Library/Logs/\(name)")
    }
    return sample
}

@MainActor private func opened(_ sample: SampleHome, fullDiskAccess: Bool = false) async -> QuickCleanModel {
    let model = sample.model(fullDiskAccess: fullDiskAccess)
    model.open()
    await model.task?.value
    return model
}

@Suite @MainActor struct QuickCleanPlacesTests {
    @Test func rowsAreOnePerAppWithSums() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        let model = await opened(sample)
        #expect(model.rows(.webCache).map(\.name) == ["Notion"])
        let notion = row("Notion", in: model)
        #expect(notion.items.count == 3 && notion.fileCount == 3)
        #expect(notion.bytes == notion.items.reduce(0) { $0 + $1.bytes } && notion.bytes >= 31_000_000)
        #expect(notion.folders.count == 3 && !notion.isOneFolder)
        #expect(model.rows(.log).map(\.name) == ["Tool"])
        #expect(row("Tool", in: model).items.count == 3 && !row("Tool", in: model).isOneFolder)
        #expect(row("Tool", in: model).folders.map { ($0 as NSString).lastPathComponent }.sorted()
                == ["Tool", "sub"])
        #expect(model.lockedRows.map(\.name) == ["com.apple.thing"])
        #expect(model.rows(.appCache).map(\.name).sorted() == ["SomethingOdd", "com.example.app", "com.example.chat"])
    }

    @Test func onlyToolRowsStartTickedAndTheHeaderAddsUp() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        let model = await opened(sample)
        #expect(model.selected.allSatisfy { $0.kind == .tool } && model.selected.count == 2)
        let tickable = (model.safeRows + model.cacheRows).reduce(0) { $0 + $1.bytes }
        let tools = model.safeRows.reduce(0) { $0 + $1.bytes }
        #expect(model.headline == "You can free \(Format.bytes(tools))")
        #expect(model.moreLine == "\(Format.bytes(tickable - tools)) more needs a look or an open app closed")
        model.toggleAll(.tool)
        #expect(model.headline == "Nothing is ticked")
        #expect(model.moreLine == "\(Format.bytes(tickable)) more needs a look or an open app closed")
        model.toggleAll(.tool)
        for kind in [QuickCleanKind.webCache, .appCache, .log] { model.toggleAll(kind) }
        #expect(model.moreLine == nil && model.selectedBytes == tickable)
    }

    @Test func lockedRowsCannotBeTicked() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        let model = await opened(sample)
        let locked = row("com.apple.thing", in: model)
        model.toggle(locked)
        model.toggleAll(.appCache)
        #expect(!model.isTicked(locked) && !model.selected.contains { $0.id == locked.id })
        #expect(!model.selectable(.appCache).contains { $0.id == locked.id })
    }

    @Test func theConfirmationWarnsOnlyAboutUnknownApps() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        let model = await opened(sample)
        model.askToDelete()
        #expect(model.confirmation?.unknownAppWarning == nil)
        model.toggle(row("SomethingOdd", in: model))
        model.askToDelete()
        #expect(model.confirmation?.unknownAppWarning
            == "DiskLyzer cannot tell which app uses SomethingOdd. Quit your apps first.")
        #expect(QuickCleanRow.unknownWarning == "DiskLyzer cannot tell which app uses this. Quit your apps first.")
    }

    @Test func partialRemovalKeepsTheRowWithTheRest() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        let model = await opened(sample)
        model.toggleAll(.tool)
        model.toggle(row("Notion", in: model))
        model.askToDelete()
        // Two folders change after the search, so they stay.
        let support = "home/Library/Application Support/Notion"
        try sample.fixture.write("\(support)/Cache/new", bytes: 10)
        try sample.fixture.write("\(support)/GPUCache/new", bytes: 10)
        await model.confirm()
        #expect(!sample.exists("Library/Application Support/Notion/Code Cache"))
        #expect(row("Notion", in: model).items.count == 2)
        #expect(model.outcome?.failures.count == 1)
        #expect(model.outcome?.failures.first?.reason.hasSuffix("(2 folders)") == true)
    }

    @Test func withoutFullDiskAccessTheListSaysSo() async throws {
        let sample = try places()
        defer { sample.fixture.remove() }
        #expect(await opened(sample).lacksFullDiskAccess)
        #expect(await opened(sample, fullDiskAccess: true).lacksFullDiskAccess == false)
    }
}
