import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// An app whose moves and emptying stay inside one made-up folder.
@MainActor private func made(_ home: SweepHome) -> AppModel {
    let store = UserDefaults(suiteName: "disklyzer-trash-\(UUID().uuidString)")!
    let root = home.mac.root
    let cleaner = Cleaner(trash: { url in
        guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
        let target = URL(fileURLWithPath: "\(root)/Trash/\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: target)
        return target
    })
    return AppModel(cleaner: cleaner, defaults: store, uninstall: home.mac.model(),
                    leftovers: home.model(.leftovers),
                    trash: TrashModel(emptier: TrashEmptier(folder: home.mac.path("Trash"))))
}

@Suite @MainActor struct EmptyTrashTests {
    @Test func nothingGoesBeforeTheConfirmationAndCancelKeepsIt() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Trash/old", bytes: 100_000)
        let app = made(home)
        await app.trash.confirm()
        await app.trash.ask()
        guard case .confirming(let found) = app.trash.stage else { return #expect(Bool(false)) }
        #expect(found.entries.map(\.name) == ["old"] && home.mac.exists("Trash/old"))
        app.trash.cancel()
        await app.trash.confirm()
        #expect(home.mac.exists("Trash/old") && app.trash.stage == .idle)
    }

    @Test func emptyingFreesSpaceAndEndsEveryUndoWhoseItemIsGone() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Home/scanned/big", bytes: 2_000_000)
        let app = made(home)
        app.scan(URL(fileURLWithPath: home.mac.path("Home/scanned")))
        await app.scanTask?.value
        await app.layoutTask?.value
        let big = try #require(app.snapshot?.children(of: 0).first)
        await app.moveToTrash([big.id], announce: true)
        #expect(app.canUndo(big.id))
        app.showSweep(.leftovers)
        await app.leftovers.task?.value
        app.leftovers.toggle(app.leftovers.groups[0])
        await app.leftovers.moveToTrash()
        #expect(app.leftovers.canUndo)
        try home.mac.app("Old Tool")
        app.showApplications()
        await app.uninstall.ready()
        app.uninstall.toggle(home.mac.path("Applications/Old Tool.app"))
        await app.uninstall.ready()
        await app.uninstall.moveToTrash()
        #expect(app.uninstall.lastRemovedAt != nil)
        await app.trash.ask()
        await app.trash.confirm()
        guard case .done(let report) = app.trash.stage else { return #expect(Bool(false)) }
        #expect(report.removed == 4 && report.kept.isEmpty && report.freedBytes > 0)
        #expect(!app.canUndo(big.id) && !app.leftovers.canUndo && app.leftovers.lastRemovedAt == nil)
        #expect(app.uninstall.lastRemovedAt == nil)
        #expect(app.removal.announced == nil && app.trash.removedAt != nil)
    }

    @Test func emptyingWaitsForMovesAndMovesWaitForEmptying() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Trash/old")
        let app = made(home)
        app.trash.isBusyElsewhere = { true }
        await app.trash.ask()
        #expect(app.trash.stage == .idle)
        app.trash.isBusyElsewhere = { false }
        app.showSweep(.leftovers)
        await app.leftovers.task?.value
        app.leftovers.toggle(app.leftovers.groups[0])
        await app.leftovers.moveToTrash()
        await app.trash.ask()
        #expect(app.trash.isBusy && app.isRemoving)
        await app.undoLast()
        #expect(!home.mac.exists("Home/Library/Caches/org.gone.painter"))
        app.trash.cancel()
        #expect(!app.isRemoving)
        await app.undoLast()
        #expect(home.mac.exists("Home/Library/Caches/org.gone.painter"))
    }

    @Test func aTrashThatCannotBeReadIsNotShownAsEmpty() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        chmod(home.mac.path("Trash"), 0o000)
        defer { chmod(home.mac.path("Trash"), 0o755) }
        let app = made(home)
        await app.trash.ask()
        guard case .failed(let why) = app.trash.stage else { return #expect(Bool(false)) }
        #expect(why.contains("Full Disk Access"))
    }
}
