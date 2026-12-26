import DiskEngine
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import DiskLyzer

private struct NoRegistry: AppRegistry {
    func paths(for identifier: String) -> [String] { [] }
    func indexedApps() -> [RegisteredApp]? { [] }
}

/// A made-up home folder with leftovers and installers, outside `/private` where all is protected.
final class SweepHome: Sendable {
    let mac: MadeUpMac
    private let open = Mutex<[String]>([])

    init() throws {
        mac = try MadeUpMac()
        try mac.app("Writer")
        for path in ["Caches/org.gone.painter", "Application Support/org.gone.painter", "Caches/com.made.other"] {
            try mac.file("Home/Library/\(path)/x", bytes: 300_000)
        }
        try mac.file("Home/Library/Caches/Slack/x")
        try mac.file("Home/Downloads/Writer-2.0-arm64.dmg", bytes: 200_000)
        try mac.file("Home/Desktop/other.pkg", bytes: 100_000)
    }

    var home: String { mac.path("Home") }
    func run(_ ids: [String]) { open.withLock { $0 = ids } }

    private var cleaner: Cleaner {
        Cleaner(trash: { [root = mac.root] url in
            guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = URL(fileURLWithPath: "\(root)/Trash/\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
    }

    @MainActor func model(_ kind: SweepModel.Kind, sweeper: (any Sweeper)? = nil) -> SweepModel {
        let sources = LeftoverSources(
            roots: mac.roots, registry: NoRegistry(),
            running: { [self] in open.withLock { $0.map { RunningProcess(bundleIdentifier: $0, path: nil) } } },
            volumes: { [] }, pluginFolders: [])
        let roots = mac.roots
        let real: any Sweeper = kind == .leftovers
            ? LeftoverFinder(sources: sources, cleaner: cleaner)
            : InstallerFinder(
                home: home,
                installed: { (try? await AppDiscovery(roots: roots).installedApps().apps) ?? [] },
                mounted: { [] }, cleaner: cleaner)
        return SweepModel(kind: kind, sweeper: sweeper ?? real, home: home, settle: .zero, announce: { _ in })
    }
}

@MainActor private func opened(_ home: SweepHome, _ kind: SweepModel.Kind) async -> SweepModel {
    let model = home.model(kind)
    model.open()
    await model.task?.value
    return model
}

@Suite @MainActor struct SweepScreenTests {
    @Test func leftoversAreGroupedAndNothingIsTicked() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        #expect(model.groups.map(\.id) == ["org.gone.painter", "com.made.other"])
        #expect(model.groups.map { $0.shared != nil } == [false, true])
        #expect(model.items.count == 3 && model.ticked.isEmpty && model.plainNames == 1)
        #expect(!model.canMove)
    }

    @Test func aGroupTicksAllItsFilesAndNoOthers() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        model.toggle(model.groups[0])
        #expect(model.ticked == Set(model.groups[0].items.map(\.path)) && model.canMove)
        model.toggle(model.groups[0])
        #expect(model.ticked.isEmpty)
        model.toggle(model.groups[1])
        #expect(model.ticked == Set(model.groups[1].items.map(\.path)))
        model.checkAgain()
        await model.task?.value
        #expect(model.ticked.isEmpty)
    }

    @Test func selectAllGoesFromNoneOrSomeToAllAndBack() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .installers)
        #expect(model.tickState() == .none && model.selectable().count == 2)
        model.toggle(model.rows[0].path)
        #expect(model.tickState() == .some)
        model.toggleAll()
        #expect(model.tickState() == .all && model.ticked.count == 2)
        model.toggleAll()
        #expect(model.tickState() == .none && model.ticked.isEmpty)
        model.toggleAll()
        #expect(model.tickState() == .all)
    }

    @Test func selectAllClearsTheOutcome() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .installers)
        model.toggle(model.rows[0].path)
        await model.moveToTrash()
        #expect(model.outcome != nil)
        model.toggleAll()
        #expect(model.outcome == nil)
    }

    @Test func aMoveShowsWhatIsMovingUntilItIsOver() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let gate = Gate()
        let real = home.model(.installers).sweeper
        let model = home.model(.installers, sweeper: GatedSweeper(real: real, gate: gate))
        model.open()
        await model.task?.value
        model.toggleAll()
        let bytes = model.selectedBytes
        let move = Task { await model.moveToTrash() }
        await gate.reached()
        #expect(model.moving == TrashMove(items: 2, bytes: bytes) && model.isRemoving)
        gate.open()
        await move.value
        #expect(model.moving == nil && !model.isRemoving && model.items.isEmpty)
        let undo = Task { await model.undo() }
        await gate.reached()
        #expect(model.moving == TrashMove(items: 2, bytes: bytes, isUndo: true))
        gate.open()
        await undo.value
        #expect(model.moving == nil)
    }

    @Test func sharedLeftoversHaveASelectAllOfTheirOwn() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        let group = try #require(model.groups.last)
        #expect(group.shared != nil)
        model.toggleAll(shared: true)
        #expect(model.ticked == Set(group.items.map(\.path)) && model.tickState(shared: true) == .all)
        #expect(model.tickState() == .none)
        model.toggle(group)
        #expect(model.ticked.isEmpty && model.tickState(shared: true) == .none)
        model.toggle(group)
        await model.moveToTrash()
        #expect(!home.mac.exists("Home/Library/Caches/com.made.other") && model.items.count == 2)
    }

    @Test func openingAgainKeepsWhatWasFoundUntilAskedToCheck() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        let group = model.groups[0]
        model.toggle(group)
        try home.mac.file("Home/Library/Caches/org.gone.writer/x")
        try FileManager.default.removeItem(atPath: group.items[0].path)
        model.close()
        model.open()
        #expect(!model.isFinding && model.items.count == 2 && model.ticked == [group.items[1].path])
        model.checkAgain()
        await model.task?.value
        #expect(model.items.count == 3)
    }

    @Test func anAppRemovedSinceMakesItSearchAgain() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        model.open(appsMovedAt: .now)
        #expect(model.isFinding)
        await model.task?.value
    }

    @Test func aStoppedSearchStartsOver() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = home.model(.installers)
        model.open()
        model.stop()
        #expect(model.wasStopped && model.checkedAt == nil)
        model.open()
        #expect(model.isFinding)
        await model.task?.value
        #expect(model.checkedAt != nil && model.items.count == 2)
    }

    @Test func selectAllNeverTouchesSharedLeftovers() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        let shared = try #require(model.groups.last?.items.first?.path)
        model.toggleAll()
        #expect(model.tickState() == .all && model.ticked.count == 2 && !model.ticked.contains(shared))
        model.toggle(shared)
        model.toggleAll()
        #expect(model.ticked == [shared] && model.tickState() == .none)
        model.toggleAll()
        #expect(model.ticked.count == 3 && model.tickState() == .all)
    }

    @Test(arguments: [false, true])
    func commandATicksAllUnlessATextFieldHasTheKeyboard(_ typing: Bool) async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .installers)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: window.frame)
        let host = NSHostingView(rootView: Color.clear.selectAllShortcut(model))
        host.frame = content.bounds
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        content.addSubview(host)
        content.addSubview(field)
        window.contentView = content
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        window.makeFirstResponder(typing ? field : nil)
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        #expect(window.performKeyEquivalent(with: event) == !typing)
        #expect(model.tickState() == (typing ? .none : .all))
    }

    @Test func movingAndUndoRestoreTheFiles() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        model.toggle(model.groups[0])
        await model.moveToTrash()
        #expect(!home.mac.exists("Home/Library/Caches/org.gone.painter"))
        #expect(model.items.count == 1 && model.ticked.isEmpty)
        #expect(model.outcome?.title.hasPrefix("Moved 2 items to the Trash") == true && model.canUndo)
        await model.undo()
        await model.task?.value
        #expect(home.mac.exists("Home/Library/Caches/org.gone.painter/x") && model.items.count == 3)
        #expect(model.outcome?.title == "Put back 2 items." && !model.canUndo)
    }

    @Test func anAppInstalledOrStartedAfterTheSearchKeepsItsFiles() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .leftovers)
        model.toggle(model.groups[0])
        home.run(["org.gone.painter"])
        await model.moveToTrash()
        #expect(home.mac.exists("Home/Library/Caches/org.gone.painter/x") && !model.canUndo)
        #expect(model.outcome?.problems.count == 2 && model.outcome?.title == "Nothing was moved.")
    }

    @Test func installersAreListedBySizeWithNameMatchesAndUnticked() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let model = await opened(home, .installers)
        #expect(model.rows.map(\.name) == ["Writer-2.0-arm64.dmg", "other.pkg"])
        #expect(model.rows.map(\.installedName) == ["Writer", nil])
        #expect(model.ticked.isEmpty && model.location(of: model.rows[1]) == "~/Desktop/other.pkg")
        model.toggle(model.rows[1].path)
        await model.moveToTrash()
        #expect(!home.mac.exists("Home/Desktop/other.pkg"))
        await model.undo()
        #expect(home.mac.exists("Home/Desktop/other.pkg"))
    }

    @Test func stoppingKeepsWhatWasFound() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let first = await opened(home, .installers)
        let item = try #require(first.rows.first)
        let model = home.model(.installers, sweeper: Endless(item: item, rest: first.sweeper))
        model.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.isFinding && model.items.count == 1)
        model.stop()
        #expect(!model.isFinding && model.wasStopped && model.items.count == 1)
    }

    @Test func thePromptHasNoHomeAndAskingSendsAndTicksNothing() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        try home.mac.file("Home/Downloads/\(NSUserName()) disk.dmg")
        let sent = Mutex<[String]>([])
        let store = UserDefaults(suiteName: "disklyzer-sweep-\(UUID().uuidString)")!
        let app = AppModel(
            ask: { _, prompt, _, _ in
                sent.withLock { $0.append(prompt) }
                return AsyncThrowingStream { $0.finish() }
            }, defaults: store, installers: home.model(.installers))
        app.showSweep(.installers)
        await app.installers.task?.value
        app.askSweep(about: nil)
        #expect(app.installers.chatOpen && sent.withLock { $0 }.isEmpty)
        let draft = try #require(app.sweepDraft("Which?"))
        #expect(sent.withLock { $0 }.isEmpty)
        #expect(!draft.prompt.contains(home.home) && !draft.prompt.contains(NSHomeDirectory()))
        #expect(!draft.prompt.contains(NSUserName()) && draft.lookInside == nil)
        #expect(draft.prompt.contains("~/Desktop/other.pkg") && draft.prompt.contains("Check first"))
        app.askSweep(about: app.installers.rows.first { $0.name == "other.pkg" })
        let one = try #require(app.sweepDraft("What is this?"))
        #expect(one.prompt.contains("other.pkg") && !one.prompt.contains("Writer-2.0"))
        app.sendSweep(one)
        await app.ask.task?.value
        #expect(sent.withLock { $0.count } == 1 && app.installers.ticked.isEmpty)
    }

    @Test func commandZBringsBackTheNewestMove() async throws {
        let home = try SweepHome()
        defer { home.mac.remove() }
        let store = UserDefaults(suiteName: "disklyzer-sweep-\(UUID().uuidString)")!
        let app = AppModel(defaults: store, leftovers: home.model(.leftovers))
        app.showSweep(.leftovers)
        await app.leftovers.task?.value
        app.leftovers.toggle(app.leftovers.groups[0])
        await app.leftovers.moveToTrash()
        await app.undoLast()
        #expect(home.mac.exists("Home/Library/Caches/org.gone.painter/x"))
    }
}

/// Finds one item and never finishes.
private struct Endless: Sweeper {
    let item: FoundItem
    /// Never a system one: removing and restoring stay in the made-up folder.
    let rest: any Sweeper

    func find() -> AsyncStream<SweepEvent> {
        AsyncStream { $0.yield(.found(item)) }
    }
    func remove(_ items: [FoundItem]) async -> UninstallReport { await rest.remove(items) }
    func restore(_ report: UninstallReport) async -> [SkippedRemoval] { await rest.restore(report) }
}

/// Holds each removal and restore until it is opened.
@MainActor final class Gate {
    private var held: CheckedContinuation<Void, Never>?
    private var watcher: CheckedContinuation<Void, Never>?

    func pass() async {
        await withCheckedContinuation {
            held = $0
            watcher?.resume()
            watcher = nil
        }
    }

    func reached() async {
        if held == nil { await withCheckedContinuation { watcher = $0 } }
    }

    func open() {
        held?.resume()
        held = nil
    }
}

private struct GatedSweeper: Sweeper {
    let real: any Sweeper
    let gate: Gate

    func find() -> AsyncStream<SweepEvent> { real.find() }
    func remove(_ items: [FoundItem]) async -> UninstallReport {
        await gate.pass()
        return await real.remove(items)
    }
    func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        await gate.pass()
        return await real.restore(report)
    }
}
