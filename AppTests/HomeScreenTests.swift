import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// An app that looks at and moves things only inside a made-up home.
@MainActor private func made(_ home: SweepHome) -> AppModel {
    let store = UserDefaults(suiteName: "disklyzer-home-\(UUID().uuidString)")!
    let quick = QuickCleanModel(home: home.home, running: { [] }, installed: { [] },
                                freeSpace: { _ in nil }, openTrash: { _ in }, announce: { _ in })
    return AppModel(defaults: store, uninstall: home.mac.model(), quick: quick,
                    leftovers: home.model(.leftovers), installers: home.model(.installers),
                    trash: TrashModel(emptier: TrashEmptier(folder: home.mac.path("Trash")), announce: { _ in }))
}

@MainActor private func checked(_ app: AppModel, _ tool: Tool) async {
    app.open(tool)
    await app.quick.task?.value
    await app.leftovers.task?.value
    await app.installers.task?.value
    app.showStart()
}

@Suite @MainActor struct ToolStatusTests {
    @Test func everyStatusHasItsText() {
        #expect(ToolStatus.blank.text == "")
        #expect(ToolStatus.notChecked.text == "Not checked")
        #expect(ToolStatus.checking.text == "Checking")
        #expect(ToolStatus.notFinished.text == "Not finished")
        #expect(ToolStatus.nothingFound.text == "Nothing found")
        #expect(ToolStatus.found(8_400_000_000).text == "\(Format.bytes(8_400_000_000)) found")
        #expect(ToolStatus.trash(12_400_000_000).text == Format.bytes(12_400_000_000))
        #expect(ToolStatus.trash(0).text == "Empty")
        #expect(ToolStatus.unreadable.text == "Not readable")
        #expect(ToolStatus.scanFirst.text == "Scan first")
        #expect(ToolStatus.afterScan.text == "After the scan")
    }

    @Test func aTileShowsItsResultAndOtherwiseWhatItIsFor() {
        #expect(Tool.quickClean.line(for: .notChecked) == "Clear app caches")
        #expect(Tool.trash.line(for: .notChecked) == "Empty it for good")
        #expect(Tool.largeFiles.line(for: .scanFirst) == "Biggest files first")
        #expect(Tool.duplicates.line(for: .blank) == "Find extra copies")
        #expect(Tool.applications.line(for: .blank) == "Uninstall apps")
        #expect(Tool.leftovers.line(for: .notChecked) == "From deleted apps")
        #expect(Tool.installers.line(for: .notChecked) == "Disk images, packages")
        for status in [ToolStatus.checking, .notFinished, .found(5), .nothingFound, .trash(5), .trash(0),
                       .unreadable, .afterScan] {
            #expect(Tool.leftovers.line(for: status) == status.text)
        }
        #expect(Tool.leftovers.spoken(for: .notChecked) == "Leftovers, From deleted apps, Not checked")
        #expect(Tool.applications.spoken(for: .blank) == "Applications, Uninstall apps")
    }

    @Test func nothingIsCheckedOnLaunchOrOnShowingTheStartScreen() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let app = made(home)
        app.showStart()
        #expect(app.quick.task == nil && app.leftovers.task == nil && app.installers.task == nil)
        #expect(app.trash.stage == .idle && app.uninstall.apps.isEmpty && !app.uninstall.isLoading)
        for tool in [Tool.quickClean, .trash, .installers, .leftovers] {
            #expect(app.status(of: tool) == .notChecked)
        }
        #expect(app.status(of: .applications) == .blank)
        #expect(app.status(of: .largeFiles) == .scanFirst && app.status(of: .duplicates) == .scanFirst)
    }

    @Test func quickCleanCountsWhatIsStillThere() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let store = UserDefaults(suiteName: "disklyzer-home-\(UUID().uuidString)")!
        let app = AppModel(defaults: store, quick: sample.model())
        await checked(app, .quickClean)
        let all = app.quick.foundBytes
        #expect(app.status(of: .quickClean) == .found(all) && all > 0)
        app.quick.askToDelete()
        await app.quick.confirm()
        guard case .found(let left) = app.status(of: .quickClean) else { return #expect(Bool(false)) }
        #expect(left < all && left > 0)
        for row in app.quick.cacheRows { app.quick.toggle(row) }
        app.quick.askToDelete()
        await app.quick.confirm()
        #expect(app.status(of: .quickClean) == .nothingFound)
    }

    @Test func aCheckThatWasStoppedOrLeftMidwayIsNotFinished() async throws {
        let sample = try SampleHome()
        defer { sample.fixture.remove() }
        let store = UserDefaults(suiteName: "disklyzer-home-\(UUID().uuidString)")!
        let endless: QuickCleanModel.Find = { _, _ in AsyncStream { _ in } }
        let app = AppModel(defaults: store, quick: sample.model(find: endless),
                           leftovers: SweepModel(kind: .leftovers, sweeper: Endless(), announce: { _ in }))
        app.showQuickClean()
        app.quick.stop()
        app.showStart()
        #expect(app.status(of: .quickClean) == .notFinished)
        app.showQuickClean()
        app.showStart()
        #expect(app.status(of: .quickClean) == .notFinished)
        app.showSweep(.leftovers)
        #expect(app.status(of: .leftovers) == .checking)
        app.showStart()
        #expect(app.status(of: .leftovers) == .notFinished)
        app.showSweep(.leftovers)
        app.leftovers.stop()
        #expect(app.status(of: .leftovers) == .notFinished)
    }

    @Test func movedItemsAreNotCountedAndUndoneOnesAreAgain() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let app = made(home)
        await checked(app, .leftovers)
        await checked(app, .installers)
        let all = app.leftovers.foundBytes
        #expect(app.status(of: .leftovers) == .found(all))
        #expect(app.status(of: .installers) == .found(app.installers.foundBytes))
        app.leftovers.toggle(app.leftovers.groups[0])
        await app.leftovers.moveToTrash()
        #expect(app.status(of: .leftovers) == .found(app.leftovers.foundBytes) && app.leftovers.foundBytes < all)
        await app.leftovers.undo()
        await app.leftovers.task?.value
        #expect(app.status(of: .leftovers) == .found(all))
    }

    @Test func theTrashSizeIsDroppedOnceItIsOutOfDate() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Trash/old", bytes: 100_000)
        let app = made(home)
        await app.trash.ask()
        app.trash.cancel()
        guard case .trash(let size) = app.status(of: .trash) else { return #expect(Bool(false)) }
        #expect(size > 0)
        await checked(app, .leftovers)
        app.leftovers.toggle(app.leftovers.groups[0])
        await app.leftovers.moveToTrash()
        #expect(app.status(of: .trash) == .notChecked)
        await app.trash.ask()
        app.trash.cancel()
        #expect(app.status(of: .trash) != .notChecked)
        await app.leftovers.undo()
        #expect(app.status(of: .trash) == .notChecked)
        await app.trash.ask()
        await app.trash.confirm()
        #expect(app.status(of: .trash) == .trash(0))
    }

    @Test func movingFromAScanOrApplicationsAlsoDropsTheTrashSize() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Home/scanned/big", bytes: 2_000_000)
        try home.mac.app("Old Tool")
        let cleaner = Cleaner(trash: { [root = home.mac.root] url in
            guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = URL(fileURLWithPath: "\(root)/Trash/\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
        let store = UserDefaults(suiteName: "disklyzer-home-\(UUID().uuidString)")!
        let app = AppModel(cleaner: cleaner, defaults: store, uninstall: home.mac.model(),
                           trash: TrashModel(emptier: TrashEmptier(folder: home.mac.path("Trash")),
                                             announce: { _ in }))
        app.removal.settle = .zero
        app.scan(URL(fileURLWithPath: home.mac.path("Home/scanned")))
        await app.scanTask?.value
        await app.layoutTask?.value
        let look = { await app.trash.ask(); app.trash.cancel() }
        await look()
        let big = try #require(app.snapshot?.children(of: 0).first?.id)
        await app.moveToTrash([big])
        #expect(app.status(of: .trash) == .notChecked)
        await look()
        await app.undo([big])
        #expect(app.status(of: .trash) == .notChecked)
        await look()
        app.showApplications()
        await app.uninstall.ready()
        app.uninstall.toggle(home.mac.path("Applications/Old Tool.app"))
        await app.uninstall.ready()
        await app.uninstall.moveToTrash()
        #expect(app.status(of: .trash) == .notChecked)
    }

    @Test func anUnreadableTrashIsNotReadable() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        chmod(home.mac.path("Trash"), 0o000)
        defer { chmod(home.mac.path("Trash"), 0o755) }
        let app = made(home)
        await app.trash.ask()
        app.trash.cancel()
        #expect(app.status(of: .trash) == .unreadable)
    }
}

/// A search that finds nothing and never ends.
private struct Endless: Sweeper {
    func find() -> AsyncStream<SweepEvent> { AsyncStream { _ in } }
    func remove(_ items: [FoundItem]) async -> UninstallReport { fatalError("Nothing to remove") }
    func restore(_ report: UninstallReport) async -> [SkippedRemoval] { [] }
}

@Suite struct LiveListHeightTests {
    @Test func itGrowsToSixRowsAndNeverShrinks() {
        #expect(LiveListHeight.rows(showing: 0, folders: 0) == 0)
        #expect(LiveListHeight.rows(showing: 0, folders: 3) == 3)
        #expect(LiveListHeight.rows(showing: 3, folders: 2) == 3)
        #expect(LiveListHeight.rows(showing: 3, folders: 9) == 6)
        #expect(LiveListHeight.rows(showing: 6, folders: 0) == 6)
    }
}
