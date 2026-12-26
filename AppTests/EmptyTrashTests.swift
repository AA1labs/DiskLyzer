import DiskEngine
import Foundation
import Synchronization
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

    @Test func finderIsOfferedOnlyAfterAPermissionFailure() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Trash/free")
        try home.mac.file("Trash/shut/inside")
        chmod(home.mac.path("Trash/shut"), 0o500)
        defer { chmod(home.mac.path("Trash/shut"), 0o755) }
        let asked = Mutex(0)
        let trash = emptierWith(home, finder: {
            asked.withLock { $0 += 1 }
            if asked.withLock({ $0 }) == 1 { throw FinderError.notAllowed }
            chmod(home.mac.path("Trash/shut"), 0o755)
            try FileManager.default.removeItem(atPath: home.mac.path("Trash/shut"))
        })
        await trash.ask()
        await trash.confirm()
        guard case .done(let report) = trash.stage else { return #expect(Bool(false)) }
        #expect(report.offersFinder && report.otherKept.isEmpty && report.needsPassword.map(\.name) == ["shut"])
        #expect(report.finderTitle == "1 item needs your password")
        await trash.confirmFinder()
        #expect(asked.withLock { $0 } == 0)
        trash.askFinder()
        #expect(trash.stage == .confirmingFinder(report) && trash.isBusy)
        await trash.confirmFinder()
        #expect(trash.stage == .finderDone(FinderError.notAllowed.errorDescription))
        trash.cancel()
        await trash.ask()
        await trash.confirm()
        trash.askFinder()
        await trash.confirmFinder()
        #expect(trash.stage == .finderDone(nil) && trash.look?.bytes == 0)
    }

    @Test func finderIsNotOfferedWhenAllWasDeleted() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Trash/free")
        let trash = emptierWith(home, finder: { Issue.record("Finder was asked") })
        await trash.ask()
        await trash.confirm()
        guard case .done(let report) = trash.stage else { return #expect(Bool(false)) }
        #expect(!report.offersFinder)
        trash.askFinder()
        #expect(trash.stage == .done(report))
    }

    private func emptierWith(_ home: SweepHome, finder: @escaping @Sendable () throws -> Void) -> TrashModel {
        TrashModel(emptier: TrashEmptier(folder: home.mac.path("Trash")), emptyWithFinder: { try finder() },
                   announce: { _ in })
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
