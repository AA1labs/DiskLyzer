import DiskEngine
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

/// Made-up apps and their files, outside `/private` where everything is protected.
/// The trash and the recycler refuse anything outside this folder.
final class MadeUpMac: Sendable {
    let root: String
    private let state = Mutex(State())

    struct State {
        var running: [RunningProcess] = []
        var quit: [String] = []
        var used: [String: Date] = [:]
        var refused: String?
        var moves = 0
        var recycled: [String] = []
        var batches = 0
    }

    init() throws {
        root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("uifixture-apps-\(UUID().uuidString)").path
        for folder in ["Applications", "Home/Library", "Library", "Trash"] {
            try FileManager.default.createDirectory(atPath: path(folder), withIntermediateDirectories: true)
        }
    }

    func remove() {
        chmod(path("Applications/Managed"), 0o755)
        try? FileManager.default.removeItem(atPath: root)
    }

    func path(_ relative: String) -> String { root + "/" + relative }
    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: path(relative)) }

    func file(_ relative: String, bytes: Int = 4000) throws {
        let url = URL(fileURLWithPath: path(relative))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    func app(_ name: String, in folder: String = "Applications", bytes: Int = 4000) throws {
        let contents = "\(folder)/\(name).app/Contents"
        try file("\(contents)/MacOS/\(name)", bytes: bytes)
        let plist = ["CFBundleIdentifier": "com.made.\(name.lowercased())", "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: path("\(contents)/Info.plist")))
    }

    var quitPaths: [String] { state.withLock { $0.quit } }
    var recycled: [String] { state.withLock { $0.recycled } }
    func run(_ names: [String]) {
        state.withLock { $0.running = names.map { RunningProcess(bundleIdentifier: "com.made.\($0)", path: nil) } }
    }
    func use(_ name: String, at date: Date) { state.withLock { $0.used[name] = date } }
    func refuse(_ suffix: String) { state.withLock { $0.refused = suffix } }

    private func move(_ url: URL) throws -> URL {
        let (number, refused) = state.withLock { $0.moves += 1; return ($0.moves, $0.refused) }
        guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
        if let refused, url.path.hasSuffix(refused) { throw CocoaError(.userCancelled) }
        let target = URL(fileURLWithPath: path("Trash/\(number)-\(url.lastPathComponent)"))
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Stands in for Finder: it moves what this user cannot, inside this folder only.
    private func forced(_ url: URL, to target: String) throws {
        state.withLock { $0.recycled.append(url.path) }
        guard url.path.hasPrefix(root + "/"), target.hasPrefix(root + "/") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let folders = [url.deletingLastPathComponent().path, (target as NSString).deletingLastPathComponent]
        let shut = folders.filter { access($0, W_OK) != 0 }
        shut.forEach { chmod($0, 0o755) }
        defer { shut.forEach { chmod($0, 0o555) } }
        try FileManager.default.moveItem(atPath: url.path, toPath: target)
    }

    var batches: Int { state.withLock { $0.batches } }

    func finder(gate: Gate? = nil, failing: FinderError? = nil) -> PrivilegedMover {
        PrivilegedMover(
            trash: { [self] urls in
                await gate?.pass()
                state.withLock { $0.batches += 1 }
                if let failing { throw failing }
                for url in urls { try forced(url, to: path("Trash/\(url.lastPathComponent)")) }
            },
            move: { [self] url, folder in
                if let failing { throw failing }
                try forced(url, to: folder.path + "/" + url.lastPathComponent)
            })
    }

    var roots: AppRoots {
        AppRoots(applicationFolders: [path("Applications")], userLibrary: path("Home/Library"),
                 systemLibrary: path("Library"))
    }

    @MainActor func model(settle: Duration = .zero, gate: Gate? = nil, failing: FinderError? = nil,
                          size: (@Sendable (String) async -> UInt64?)? = nil) -> UninstallModel {
        let metadata = AppMetadata(
            entitledGroups: { _ in [] },
            lastUsed: { [self] path in
                state.withLock { $0.used[((path as NSString).lastPathComponent as NSString).deletingPathExtension] }
            })
        return UninstallModel(
            discovery: AppDiscovery(roots: roots, metadata: metadata),
            finder: RelatedFileFinder(roots: roots),
            uninstaller: Uninstaller(cleaner: Cleaner(trash: { [self] in try move($0) }), roots: roots,
                                     mover: finder(gate: gate, failing: failing), trash: path("Trash")),
            running: { [self] in state.withLock { $0.running } },
            quit: { [self] apps in state.withLock { $0.quit += apps.map(\.path); $0.running = [] } },
            settle: settle, size: size)
    }
}

/// Alpha and Beta, each with a cache, a preferences file and a possible match.
func twoApps() throws -> MadeUpMac {
    let mac = try MadeUpMac()
    for (name, bytes) in [("Alpha", 4000), ("Beta", 900_000)] {
        try mac.app(name, bytes: bytes)
        try mac.file("Home/Library/Caches/com.made.\(name.lowercased())/blob")
        try mac.file("Home/Library/Preferences/com.made.\(name.lowercased()).plist")
        try mac.file("Home/Library/Application Support/\(name)/blob")
    }
    return mac
}

@MainActor private func opened(_ mac: MadeUpMac, ticking names: [String] = [],
                               settle: Duration = .zero, gate: Gate? = nil) async -> UninstallModel {
    let model = mac.model(settle: settle, gate: gate)
    model.open()
    await model.ready()
    for name in names { model.toggle(mac.path("Applications/\(name).app")) }
    await model.ready()
    return model
}

@Suite @MainActor struct UninstallModelTests {
    @Test func listsAppsAndFillsInSizes() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac)
        #expect(model.visibleApps.map(\.name) == ["Alpha", "Beta"])
        #expect(model.visibleApps.allSatisfy { (model.sizes[$0.path] ?? 0) >= 4000 })
        #expect(model.groups.isEmpty && !model.canMove && !model.isLoading)
    }

    @Test func openingAgainKeepsTheSizesOfTheSameApps() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac)
        let alpha = mac.path("Applications/Alpha.app")
        let size = try #require(model.sizes[alpha])
        try mac.app("Gamma")
        try mac.file("Applications/Alpha.app/Contents/more", bytes: 500_000)
        model.open()
        #expect(model.apps.count == 2 && model.sizes.count == 2)
        await model.ready()
        #expect(model.sizes[alpha] == size && model.sizes.count == 3)
    }

    @Test func multipleSelectionTicksOnlyWhatIsCertain() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac, ticking: ["Alpha", "Beta"])
        #expect(model.groups.map(\.app.name) == ["Alpha", "Beta"])
        #expect(model.groups.allSatisfy { $0.certain.count == 2 && $0.possible.count == 1 && $0.admin.isEmpty })
        #expect(model.summary.apps == 2 && model.summary.files == 4 && model.summary.bytes > 900_000)
        #expect(model.summaryText.hasPrefix("2 apps, 4 files, "))
        #expect(model.canMove && !model.needsPassword)
    }

    @Test func tickingAndUntickingItemsChangesWhatMoves() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac, ticking: ["Alpha"])
        let group = try #require(model.groups.first)
        let cache = try #require(group.certain.first { $0.kind == .caches })
        let support = try #require(group.possible.first)
        model.choose(cache, false)
        model.choose(support, true)
        #expect(!model.isChosen(cache) && model.isChosen(support) && model.summary.files == 2)
        await model.moveToTrash()
        #expect(!mac.exists("Applications/Alpha.app") && !mac.exists("Home/Library/Application Support/Alpha"))
        #expect(mac.exists("Home/Library/Caches/com.made.alpha"))
        #expect(model.visibleApps.map(\.name) == ["Beta"] && model.ticked.isEmpty)
    }

    @Test func aRunningAppBlocksTheMoveUntilItQuits() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        mac.run(["alpha"])
        let model = await opened(mac, ticking: ["Alpha", "Beta"])
        #expect(model.running.map(\.name) == ["Alpha"] && !model.canMove)
        await model.moveToTrash()
        #expect(mac.exists("Applications/Alpha.app") && mac.exists("Applications/Beta.app"))
        model.quitRunning()
        #expect(mac.quitPaths == [mac.path("Applications/Alpha.app")])
        model.refreshRunning()
        #expect(model.running.isEmpty && model.canMove)
    }

    @Test func anAppThatStartedMeanwhileStopsTheMove() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac, ticking: ["Alpha"])
        mac.run(["alpha"])
        await model.moveToTrash()
        #expect(mac.exists("Applications/Alpha.app") && model.running.map(\.name) == ["Alpha"])
    }

    @Test func aPartialFailureKeepsThatAppsFilesAndSaysWhy() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        mac.refuse("Beta.app")
        let model = await opened(mac, ticking: ["Alpha", "Beta"])
        await model.moveToTrash()
        let outcome = try #require(model.outcome)
        #expect(outcome.apps == 1 && outcome.files == 2)
        // Its files stayed with it, which goes without saying.
        #expect(outcome.problems.isEmpty && outcome.lines.map(\.id).count == 2)
        #expect(outcome.lines.filter { $0.reason != nil }.count == 1 && outcome.title.hasPrefix("Moved 1 of 2 apps"))
        #expect(outcome.lines.first { $0.reason == nil }?.iconPath.contains("/Trash/") == true)
        #expect(!model.ticked.isEmpty)
        model.dismissOutcome()
        #expect(model.outcome == nil && model.groups.count == 1)
        #expect(mac.exists("Applications/Beta.app") && mac.exists("Home/Library/Caches/com.made.beta"))
        #expect(model.visibleApps.map(\.name) == ["Beta"])
    }

    @Test func undoPutsTheWholeBatchBackAndIgnoresADoubleClick() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac, ticking: ["Alpha", "Beta"], settle: .milliseconds(100))
        await model.moveToTrash()
        await model.undo()
        #expect(!mac.exists("Applications/Alpha.app") && model.lastRemovedAt != nil)
        try await Task.sleep(for: .milliseconds(150))
        await model.undo()
        await model.ready()
        #expect(mac.exists("Applications/Alpha.app") && mac.exists("Home/Library/Caches/com.made.beta"))
        #expect(model.visibleApps.count == 2 && model.lastRemovedAt == nil)
        #expect(model.outcome?.restored == true && model.outcome?.problems.isEmpty == true)
    }

    @Test func anAdministratorAppGoesThroughFinderAndComesBack() async throws {
        let mac = try MadeUpMac()
        defer { mac.remove() }
        try mac.app("Locked", in: "Applications/Managed")
        chmod(mac.path("Applications/Managed"), 0o555)
        let model = mac.model()
        model.open()
        await model.ready()
        model.toggle(mac.path("Applications/Managed/Locked.app"))
        await model.ready()
        #expect(model.needsPassword && model.canMove)
        await model.moveToTrash()
        #expect(mac.batches == 1 && !mac.exists("Applications/Managed/Locked.app"))
        #expect(model.outcome?.needsAutomation == false)
        await model.undo()
        #expect(model.outcome?.problems.isEmpty == true && mac.exists("Applications/Managed/Locked.app"))
    }

    @Test func aMoveShowsWhatIsMovingUntilItIsOver() async throws {
        let mac = try MadeUpMac()
        defer { mac.remove() }
        try mac.app("Locked", in: "Applications/Managed")
        try mac.file("Home/Library/Caches/com.made.locked/blob")
        chmod(mac.path("Applications/Managed"), 0o555)
        let gate = Gate()
        let model = await opened(mac, ticking: ["Managed/Locked"], gate: gate)
        let bytes = model.summary.bytes
        #expect(bytes > 0 && model.moving == nil && model.nextUndo == nil)
        let move = Task { await model.moveToTrash() }
        await gate.reached()
        #expect(model.moving == TrashMove(items: 2, bytes: bytes, steps: 2, name: "Locked") && model.isRemoving)
        gate.open()
        await move.value
        #expect(model.moving == nil && !model.isRemoving)
        #expect(model.nextUndo == TrashMove(items: 2, bytes: bytes, isUndo: true))
        await model.undo()
        #expect(model.moving == nil && model.nextUndo == nil)
    }

    @Test func rowsStayInPlaceWhileSizesAreMeasuredAgain() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = await opened(mac)
        model.sort = .size
        #expect(model.visibleApps.map(\.name) == ["Beta", "Alpha"] && !model.isMeasuring)
        model.open()
        var orders: Set<[String]> = []
        for _ in 0..<200 {
            orders.insert(model.visibleApps.map(\.name))
            await Task.yield()
        }
        await model.ready()
        orders.insert(model.visibleApps.map(\.name))
        #expect(orders == [["Beta", "Alpha"]])
    }

    @Test func searchAndSort() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        var model = await opened(mac)
        #expect(!model.hasLastUsed && model.sortChoices == [.name, .size])
        model.sort = .size
        #expect(model.visibleApps.map(\.name) == ["Beta", "Alpha"])
        model.search = "alp"
        #expect(model.visibleApps.map(\.name) == ["Alpha"])
        mac.use("Beta", at: Date(timeIntervalSince1970: 100))
        model = await opened(mac)
        #expect(model.sortChoices == [.name, .size, .lastUsed])
        mac.use("Alpha", at: Date(timeIntervalSince1970: 200))
        model = await opened(mac)
        model.sort = .lastUsed
        #expect(model.visibleApps.map(\.name) == ["Alpha", "Beta"])
    }

    @Test func commandZUndoesTheNewestRemovalFromAnyScreen() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        try mac.file("scanned/media/movie.bin", bytes: 2_000_000)
        let app = AppModel(cleaner: Cleaner(trash: { url in
            let target = URL(fileURLWithPath: mac.path("Trash/scan-\(url.lastPathComponent)"))
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }), defaults: UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!,
                           uninstall: mac.model())
        app.removal.settle = .zero
        app.scan(URL(fileURLWithPath: mac.path("scanned")))
        await app.scanTask?.value
        let media = try #require(app.snapshot?.children(of: 0).first).id
        await app.moveToTrash([media])
        app.showStart()
        app.showApplications()
        #expect(app.screen == .applications)
        await app.uninstall.ready()
        app.uninstall.toggle(mac.path("Applications/Alpha.app"))
        await app.uninstall.ready()
        await app.uninstall.moveToTrash()
        await app.undoLast()
        #expect(mac.exists("Applications/Alpha.app") && !mac.exists("scanned/media"))
        await app.undoLast()
        #expect(mac.exists("scanned/media/movie.bin"))
    }

    @Test func applicationsStayClosedDuringAScan() async throws {
        let mac = try MadeUpMac()
        defer { mac.remove() }
        let app = AppModel(defaults: UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!,
                           scanFolder: { _, _ in AsyncThrowingStream { _ in } }, uninstall: mac.model())
        app.scan(URL(fileURLWithPath: mac.root))
        app.showApplications()
        #expect(app.screen == .start)
    }
}
