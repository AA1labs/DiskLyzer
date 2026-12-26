import DiskEngine
import Foundation
import Observation

/// The installed apps, what is ticked, and moving it to the Trash and back.
@Observable @MainActor final class UninstallModel {
    enum Sort: String, CaseIterable { case name = "Name", size = "Size", lastUsed = "Last Used" }

    private(set) var apps: [InstalledApp] = []
    private(set) var sizes: [String: UInt64] = [:]
    /// The sizes the list is sorted by. They change once all are known, so that rows do not jump
    /// while they are measured.
    private var settledSizes: [String: UInt64] = [:]
    private(set) var isMeasuring = false
    /// How many apps have been measured, or could not be.
    private(set) var measured = 0
    /// Whether the list has been shown complete once. Until then the animation stays.
    private(set) var hasListed = false
    var isPreparing: Bool { !hasListed }
    /// Shown while the first reading of the apps is still going on.
    private(set) var earlyPaths: [String] = []
    private(set) var isLoading = false
    /// What is on its way to the Trash, or back.
    private(set) var moving: TrashMove?
    var isRemoving: Bool { moving != nil }
    /// When something was last moved to the Trash or put back.
    private(set) var trashMovedAt: ContinuousClock.Instant?
    var search = ""
    var sort = Sort.name
    private(set) var ticked: Set<String> = []
    /// What the user changed. Everything else follows the confidence of the match.
    private var choices: [String: Bool] = [:]
    private(set) var related: RelatedScan?
    private(set) var isFinding = false
    private var unreadableFolders: [String] = []
    /// The ticked apps that are running.
    private(set) var running: [InstalledApp] = []
    private(set) var outcome: UninstallOutcome?
    /// Removals that can still be undone, oldest first.
    private var batches: [Batch] = []
    private var changed: ContinuousClock.Instant?

    private struct Batch {
        let report: UninstallReport
        let bytes: UInt64
        let at: ContinuousClock.Instant
    }

    private let discovery: AppDiscovery
    private let finder: RelatedFileFinder
    private let uninstaller: Uninstaller
    private let processes: @MainActor () -> [RunningProcess]
    private let quit: @MainActor ([InstalledApp]) -> Void
    private let settle: Duration
    private let size: @Sendable (String) async -> UInt64?
    /// Sizing waits mostly on the disk, and more at once stops paying.
    private static let measuredAtOnce = 6
    private var loadTask: Task<Void, Never>?
    private var sizeTask: Task<Void, Never>?
    private var indexTask: Task<RelatedIndex?, Never>?
    private var findTask: Task<Void, Never>?

    init(discovery: AppDiscovery = AppDiscovery(), finder: RelatedFileFinder = RelatedFileFinder(),
         uninstaller: Uninstaller = Uninstaller(),
         running: @escaping @MainActor () -> [RunningProcess] = { systemRunningProcesses() },
         quit: @escaping @MainActor ([InstalledApp]) -> Void = { SystemActions.quit($0) },
         settle: Duration = .milliseconds(600), size: (@Sendable (String) async -> UInt64?)? = nil) {
        self.size = size ?? { try? await discovery.size(of: $0) }
        self.discovery = discovery
        self.finder = finder
        self.uninstaller = uninstaller
        processes = running
        self.quit = quit
        self.settle = settle
    }

    // MARK: Loading

    /// Reads the apps again. The first time, the list waits for every size; later it stays on
    /// screen and only what is new or changed is measured.
    func open() {
        // A first reading that is still going on is left to finish.
        guard !isRemoving, hasListed || !(isLoading || isMeasuring) else { return }
        reload()
    }

    private func reload() {
        [loadTask, sizeTask, findTask].forEach { $0?.cancel() }
        indexTask?.cancel()
        isLoading = true
        indexTask = nil
        related = nil
        loadTask = Task { [weak self, discovery] in
            let early = try? await discovery.bundlePaths()
            if !Task.isCancelled { self?.earlyPaths = early ?? [] }
            let found = try? await discovery.installedApps(measureSizes: false)
            guard let self, !Task.isCancelled, let found else { return }
            receive(found)
        }
    }

    private func receive(_ found: InstalledAppScan) {
        // An app that is still the same one keeps its size, so opening the screen again is quick.
        let before = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        sizes = sizes.filter { path, _ in
            guard let old = before[path], let new = found.apps.first(where: { $0.path == path }) else { return false }
            return old.identity == new.identity && old.version == new.version
        }
        apps = found.apps
        unreadableFolders = found.unreadable
        isLoading = false
        ticked.formIntersection(apps.map(\.path))
        indexTask = Task { [finder, apps] in try? await finder.index(installed: apps) }
        measure()
        find()
    }

    private func measure() {
        settledSizes = sizes
        isMeasuring = true
        let wanted = apps.map(\.path).filter { sizes[$0] == nil }
        measured = apps.count - wanted.count
        sizeTask = Task { [weak self, size] in
            await measureEach(wanted, atOnce: Self.measuredAtOnce, size: size) { path, bytes in
                self?.sizes[path] = bytes
                self?.measured += 1
            }
            if !Task.isCancelled { self?.endMeasuring() }
        }
    }

    private func endMeasuring() {
        settledSizes = sizes
        isMeasuring = false
        hasListed = true
    }

    /// Waits for everything that was started.
    func ready() async {
        await loadTask?.value
        await sizeTask?.value
        await findTask?.value
    }

    // MARK: The list

    var hasLastUsed: Bool { apps.contains { $0.lastUsed != nil } }
    var sortChoices: [Sort] { Sort.allCases.filter { $0 != .lastUsed || hasLastUsed } }

    var visibleApps: [InstalledApp] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        let found = wanted.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(wanted) }
        switch sort {
        case .name: return found
        case .size: return found.sorted { (settledSizes[$0.path] ?? 0) > (settledSizes[$1.path] ?? 0) }
        case .lastUsed: return found.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        }
    }

    #if DEBUG
    /// The first reading of the apps, for a picture.
    func showSampleReading(_ paths: [String]) {
        (apps, earlyPaths, isLoading, hasListed) = ([], paths, true, false)
    }

    /// Partway through measuring, for a picture.
    func showSampleMeasuring() {
        let done = Set(apps.prefix(apps.count * 3 / 5).map(\.path))
        sizes = sizes.filter { done.contains($0.key) }
        (measured, isMeasuring, hasListed) = (done.count, true, false)
    }

    /// A move that never ends, for checking the screen. Nothing is moved.
    func showSampleMoving() {
        moving = TrashMove(items: 9, bytes: 630_700_000, done: 2, steps: 5, name: "Paper Plane")
    }
    #endif

    func toggle(_ path: String) {
        guard !isRemoving, apps.contains(where: { $0.path == path && $0.isRemovable }) else { return }
        ticked.formSymmetricDifference([path])
        outcome = nil
        find()
    }

    var selected: [InstalledApp] { apps.filter { ticked.contains($0.path) } }

    private func find() {
        findTask?.cancel()
        let chosen = selected
        running = []
        refreshRunning()
        guard !chosen.isEmpty, let indexTask else {
            related = nil
            isFinding = false
            return
        }
        isFinding = true
        findTask = Task { [weak self] in
            let index = await indexTask.value
            let found = try? await index?.items(for: chosen)
            guard let self, !Task.isCancelled else { return }
            related = found
            isFinding = false
        }
    }

    // MARK: What would move

    /// One group for each ticked app. An item of several apps is in the first one only.
    var groups: [UninstallGroup] {
        // Items found for an earlier selection are left out until the new answer arrives.
        let items = (related?.items ?? []).filter { $0.owners.allSatisfy(ticked.contains) }
        let byOwner = Dictionary(grouping: items) { $0.owners.first ?? "" }
        return selected.map { UninstallGroup(app: $0, items: byOwner[$0.path] ?? []) }
    }

    func isChosen(_ item: RelatedItem) -> Bool {
        !item.needsAdministrator && (choices[item.path] ?? item.isPreselected)
    }

    func choose(_ item: RelatedItem, _ chosen: Bool) {
        if !item.needsAdministrator { choices[item.path] = chosen }
    }

    private var chosenItems: [RelatedItem] {
        groups.flatMap { $0.certain + $0.possible }.filter(isChosen)
    }

    var summary: (apps: Int, files: Int, bytes: UInt64) {
        let items = chosenItems
        let bundles = selected.reduce(0) { $0 + (sizes[$1.path] ?? 0) }
        return (selected.count, items.count, items.reduce(bundles) { $0 + $1.bytes })
    }

    var summaryText: String {
        let now = summary
        return "\(Format.count(now.apps, "app")), \(Format.count(now.files, "file")), \(Format.bytes(now.bytes))"
    }

    var needsPassword: Bool { selected.contains(where: \.needsAdministrator) }

    var unreadable: Bool { !unreadableFolders.isEmpty || related?.unreadable.isEmpty == false }

    var canMove: Bool {
        !ticked.isEmpty && running.isEmpty && !isFinding && !isRemoving && related != nil
    }

    // MARK: Running apps

    func refreshRunning() {
        let now = ticked.isEmpty ? [] : runningApps(among: selected, running: processes)
        if now != running { running = now }
    }

    /// Asks them to quit in the usual way, so each can still offer to save.
    func quitRunning() {
        quit(running)
        refreshRunning()
    }

    // MARK: Removing and undo

    var lastRemovedAt: ContinuousClock.Instant? { batches.last?.at }

    private var isSettled: Bool { changed.map { ContinuousClock.now - $0 >= settle } ?? true }

    func moveToTrash() async {
        refreshRunning()
        guard canMove, isSettled else { return }
        let (chosen, items, measured) = (selected, chosenItems, sizes)
        moving = TrashMove(items: chosen.count + items.count, bytes: summary.bytes,
                           steps: chosen.count + (items.isEmpty ? 0 : 1), name: chosen.first?.name)
        let report = await uninstaller.remove(apps: chosen, items: items) { done, name in
            Task { @MainActor [weak self] in self?.show(done, name: name ?? "the files") }
        }
        let moved = UninstallOutcome(report: report, apps: chosen, items: items, sizes: measured)
        outcome = moved
        if report.results.contains(where: { $0.error == nil }) {
            batches.append(Batch(report: report, bytes: moved.bytes, at: .now))
            trashMovedAt = .now
        }
        let gone = Set(report.results.filter { $0.error == nil }.map(\.item.path))
        apps.removeAll { gone.contains($0.path) }
        ticked.subtract(gone)
        choices = [:]
        finishChange()
    }

    /// Progress can arrive late, so it never goes back or outlives the move.
    private func show(_ done: Int, name: String) {
        guard let now = moving, !now.isUndo, done >= now.done else { return }
        moving?.done = done
        moving?.name = name
    }

    /// Closes the result. What could not be moved is still ticked.
    func dismissOutcome() {
        if !isRemoving { outcome = nil }
    }

    /// What an undo would put back.
    var nextUndo: TrashMove? {
        batches.last.map { batch in
            TrashMove(items: batch.report.results.count { $0.error == nil }, bytes: batch.bytes, isUndo: true)
        }
    }

    /// Puts the newest removal back.
    func undo() async {
        guard !isRemoving, isSettled, let batch = batches.last else { return }
        moving = nextUndo
        batches.removeLast()
        let failed = await uninstaller.restore(batch.report)
        trashMovedAt = .now
        outcome = UninstallOutcome(restored: batch.report, failed: failed)
        finishChange()
    }

    /// Drops the removals that the emptied Trash no longer holds.
    func forgetEmptied() {
        let newest = batches.last?.at
        batches.removeAll { !$0.report.isStillInTrash }
        if batches.last?.at != newest { outcome = nil }
    }

    private func finishChange() {
        moving = nil
        changed = .now
        reload()
    }
}
