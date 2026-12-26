import DiskEngine
import Foundation
import Observation
import SwiftUI

/// The leftovers of one app.
struct SweepGroup: Identifiable {
    /// The identifier they are grouped under.
    let id: String
    let name: String
    let items: [FoundItem]
    var shared: String? { items.compactMap(\.shared).first }
    var bytes: UInt64 { items.reduce(0) { $0 + $1.bytes } }
}

/// What the last move or undo did.
struct SweepOutcome {
    struct Problem: Identifiable {
        let path: String
        let reason: String
        var id: String { path }
    }

    let title: String
    let movedSomething: Bool
    let problems: [Problem]

    init(moved report: UninstallReport) {
        let gone = report.results.filter { $0.error == nil }
        movedSomething = !gone.isEmpty
        let bytes = gone.reduce(0) { $0 + $1.item.bytes }
        title = gone.isEmpty ? "Nothing was moved."
            : "Moved \(Format.count(gone.count, "item")) to the Trash (\(Format.bytes(bytes)))."
        problems = report.results.compactMap { result in
            result.error.map { Problem(path: result.item.path, reason: $0) }
        } + report.skipped.map { Problem(path: $0.path, reason: $0.reason) }
    }

    init(restored report: UninstallReport, failed: [SkippedRemoval]) {
        movedSomething = false
        let count = report.results.filter { $0.error == nil }.count - failed.count
        title = "Put back \(Format.count(count, "item"))."
        problems = failed.map { Problem(path: $0.path, reason: $0.reason) }
    }
}

/// The Leftovers or Old Installers list, what is ticked, and moving it to the Trash and back.
@Observable @MainActor final class SweepModel {
    enum Kind {
        case leftovers, installers
        var title: String { self == .leftovers ? "Leftovers" : "Old Installers" }
    }

    let kind: Kind
    private(set) var items: [FoundItem] = []
    private(set) var progress: SweepProgress?
    private(set) var isFinding = false
    private(set) var wasStopped = false
    /// When the last search ran to its end. Nil before that.
    private(set) var checkedAt: CheckTime?
    var hasFinished: Bool { checkedAt != nil }
    /// What is on its way to the Trash, or back.
    private(set) var moving: TrashMove?
    var isRemoving: Bool { moving != nil }
    /// When something was last moved to the Trash or put back.
    private(set) var trashMovedAt: ContinuousClock.Instant?
    private(set) var notes: [String] = []
    private(set) var unreadable: [String] = []
    private(set) var plainNames = 0
    private(set) var ticked: Set<String> = []
    private(set) var outcome: SweepOutcome?
    private(set) var removedAt: Date?
    private(set) var task: Task<Void, Never>?
    /// The row that shows its details.
    var expanded: String?
    var chatOpen = false
    /// The row the chat is about. Nil for all of them.
    var subject: String?
    @ObservationIgnored private var chatKeys: [String: NodeID] = [:]
    @ObservationIgnored private var nextChatKey: NodeID
    /// Removals that can still be undone, oldest first.
    private var batches: [Batch] = []
    private var changed: ContinuousClock.Instant?

    private struct Batch {
        let report: UninstallReport
        let at: ContinuousClock.Instant
    }

    let sweeper: any Sweeper
    private let home: String
    private let settle: Duration
    private let announce: @MainActor (String) -> Void

    init(kind: Kind, sweeper: (any Sweeper)? = nil, home: String = NSHomeDirectory(),
         settle: Duration = .milliseconds(600),
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }) {
        self.kind = kind
        self.sweeper = sweeper ?? (kind == .leftovers ? LeftoverFinder() : InstallerFinder())
        self.home = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        self.settle = settle
        self.announce = announce
        // Above Quick Clean's keys, so that no two lists share an answer.
        nextChatKey = QuickCleanModel.firstChatKey + (kind == .leftovers ? 200_000 : 400_000)
    }

    // MARK: Finding

    /// Shows what was found earlier in this session, without searching again. An app moved to the
    /// Trash or put back since `appsMovedAt` changes what is left over, so then it searches.
    func open(appsMovedAt: ContinuousClock.Instant? = nil) {
        guard !isRemoving else { return }
        outcome = nil
        guard let checkedAt, checkedAt.isAfter(appsMovedAt) else { return find() }
        dropMissing()
    }

    /// Leaves out what was removed by something else since the search.
    private func dropMissing() {
        items.removeAll { !FileCheck.exists($0.path) }
        ticked.formIntersection(items.map(\.path))
        if let expanded, !FileCheck.exists(expanded) { self.expanded = nil }
        subject = nil
    }

    func checkAgain() {
        if !isRemoving { find() }
    }

    /// Keeps what was found.
    func stop() {
        guard isFinding else { return }
        task?.cancel()
        isFinding = false
        wasStopped = true
        announce("Stopped. The list is incomplete.")
    }

    func close() {
        task?.cancel()
        isFinding = false
    }

    private func find() {
        task?.cancel()
        (items, notes, ticked, plainNames) = ([], [], [], 0)
        unreadable = []
        (progress, expanded, subject, wasStopped) = (nil, nil, nil, false)
        chatKeys = [:]
        checkedAt = nil
        isFinding = true
        announce("Looking for \(kind.title.lowercased())")
        task = Task { [weak self, sweeper] in
            for await event in sweeper.find() {
                if Task.isCancelled { return }
                self?.receive(event)
            }
            if !Task.isCancelled { self?.end() }
        }
    }

    private func receive(_ event: SweepEvent) {
        switch event {
        case .progress(let now): progress = now
        case .found(let item): items.append(item)
        case .note(let text): notes.append(text)
        case .unreadable(let folder): unreadable.append(folder)
        case .plainNames(let count): plainNames = count
        }
    }

    private func end() {
        isFinding = false
        checkedAt = CheckTime()
        announce("Found \(Format.count(items.count, "item")), \(Format.bytes(foundBytes))")
    }

    // MARK: The list

    /// Largest first.
    var rows: [FoundItem] { items.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) } }
    var foundBytes: UInt64 { items.reduce(0) { $0 + $1.bytes } }

    /// Those not shared first, each part largest first.
    var groups: [SweepGroup] {
        Dictionary(grouping: rows) { $0.group ?? $0.path }
            .map { SweepGroup(id: $0.key, name: $0.value.first?.name ?? $0.key, items: $0.value) }
            .sorted { a, b in
                if (a.shared == nil) != (b.shared == nil) { return a.shared == nil }
                return (a.bytes, b.id) > (b.bytes, a.id)
            }
    }

    /// The path as written from the home folder.
    func location(of item: FoundItem) -> String {
        item.path.hasPrefix(home + "/") ? "~" + item.path.dropFirst(home.count) : item.path
    }

    // MARK: Ticking

    func toggle(_ path: String) {
        guard !isRemoving, items.contains(where: { $0.path == path }) else { return }
        ticked.formSymmetricDifference([path])
        outcome = nil
    }

    func isTicked(_ group: SweepGroup) -> Bool { group.items.allSatisfy { ticked.contains($0.path) } }

    func toggle(_ group: SweepGroup) {
        guard !isRemoving else { return }
        let paths = group.items.map(\.path)
        if isTicked(group) { ticked.subtract(paths) } else { ticked.formUnion(paths) }
        outcome = nil
    }

    /// What one Select All covers: every installer, or one of the two parts of the leftovers.
    func selectable(shared: Bool = false) -> [String] {
        if kind == .installers { return shared ? [] : rows.map(\.path) }
        return groups.filter { ($0.shared != nil) == shared }.flatMap(\.items).map(\.path)
    }

    func tickState(shared: Bool = false) -> TickState {
        let paths = selectable(shared: shared)
        return TickState(ticked: paths.filter(ticked.contains).count, of: paths.count)
    }

    /// Ticks all of one part, or unticks them if all are ticked. The other part stays as it is.
    func toggleAll(shared: Bool = false) {
        let paths = selectable(shared: shared)
        guard !isRemoving, !isFinding, !paths.isEmpty else { return }
        if tickState(shared: shared) == .all { ticked.subtract(paths) } else { ticked.formUnion(paths) }
        outcome = nil
    }

    var selected: [FoundItem] { rows.filter { ticked.contains($0.path) } }
    var selectedBytes: UInt64 { selected.reduce(0) { $0 + $1.bytes } }
    var canMove: Bool { !ticked.isEmpty && !isFinding && !isRemoving }

    func chatKey(for row: String?) -> NodeID {
        if let known = chatKeys[row ?? ""] { return known }
        chatKeys[row ?? ""] = nextChatKey
        nextChatKey += 1
        return nextChatKey - 1
    }

    // MARK: Removing and undo

    var canUndo: Bool { !batches.isEmpty && !isRemoving }
    var lastRemovedAt: ContinuousClock.Instant? { batches.last?.at }
    private var isSettled: Bool { changed.map { ContinuousClock.now - $0 >= settle } ?? true }

    func moveToTrash() async {
        guard canMove, isSettled else { return }
        let chosen = selected
        moving = TrashMove(items: chosen.count, bytes: selectedBytes)
        let report = await sweeper.remove(chosen)
        let gone = Set(report.results.filter { $0.error == nil }.map(\.item.path))
        items.removeAll { gone.contains($0.path) }
        ticked = []
        if let expanded, gone.contains(expanded) { self.expanded = nil }
        if let subject, gone.contains(subject) { self.subject = nil }
        if !gone.isEmpty {
            batches.append(Batch(report: report, at: .now))
            removedAt = .now
            trashMovedAt = .now
        }
        outcome = SweepOutcome(moved: report)
        finishChange()
    }

    /// Puts the newest removal back and looks again.
    func undo() async {
        guard !isRemoving, isSettled, let batch = batches.last else { return }
        let back = batch.report.results.filter { $0.error == nil }.map(\.item)
        moving = TrashMove(items: back.count, bytes: back.reduce(0) { $0 + $1.bytes }, isUndo: true)
        batches.removeLast()
        let failed = await sweeper.restore(batch.report)
        trashMovedAt = .now
        let result = SweepOutcome(restored: batch.report, failed: failed)
        finishChange()
        find()
        outcome = result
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
        announce(outcome?.title ?? "")
    }

    #if DEBUG
    /// A move that never ends, for checking the screen. Nothing is moved.
    func showSampleMoving() { moving = TrashMove(items: ticked.count, bytes: selectedBytes) }
    #endif
}
