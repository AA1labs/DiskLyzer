import DiskEngine
import Foundation

/// What was removed during this scan, and what is being done about it now.
struct RemovalLog {
    struct Record: Sendable {
        let item: CollectedItem
        let method: RemovalMethod
        let trashed: URL?
        /// False once the Trash no longer holds the item.
        var isInTrash = true
    }

    /// Where the reminder that the Trash holds the space is shown, once for each scan.
    enum Reminder: Equatable { case bar, turn(UUID) }

    var records: [NodeID: Record] = [:]
    var errors: [NodeID: String] = [:]
    var busy: Set<NodeID> = []
    var changed: [NodeID: ContinuousClock.Instant] = [:]
    /// When each item went to the Trash, to tell which removal was the latest.
    var movedAt: [NodeID: ContinuousClock.Instant] = [:]
    /// Each move to Trash, oldest first.
    var moves: [[NodeID]] = []
    /// What "Move All to Trash" has moved, for "Undo All".
    var movedSafe: [NodeID] = []
    /// The move the bar above the collector offers to undo.
    var announced: [NodeID]?
    var reminder: Reminder?
    var pending = 0
    var tail: Task<Void, Never>?
    /// Clicks are ignored this long after a row changes, so that a double click acts once.
    var settle = Duration.milliseconds(600)
}

enum RowState: Equatable {
    case available
    case refused(String)
    case working
    case inTrash(canUndo: Bool)
    case deleted, removed

    var isGone: Bool {
        switch self {
        case .inTrash, .deleted, .removed: true
        default: false
        }
    }
}

extension AppModel {
    /// Shown wherever a control waits for the scan.
    static let unavailableReason = "Available when the scan finishes"

    // MARK: What a row shows

    func rowState(_ item: SuggestedItem) -> RowState {
        // Listed problems were checked when the map was made. Moving them checks again.
        rowState(id: item.id, trail: item.trail) {
            map.items[item.id] != nil ? map.refusals[item.id] : refusal(for: item.id)
        }
    }

    /// What any row shows. `trail` leads from the root to the item, and `reason` is why it stays.
    func rowState(id: NodeID, trail: [NodeID], reason: () -> String?) -> RowState {
        if removal.busy.contains(id) { return .working }
        if let record = removal.records[id] {
            return record.method == .trash ? .inTrash(canUndo: canUndo(id)) : .deleted
        }
        // It may have gone with a folder above it.
        if let above = trail.reversed().lazy.compactMap({ self.removal.records[$0] }).first {
            return above.method == .trash ? .inTrash(canUndo: false) : .deleted
        }
        guard snapshot?.info(id) != nil else { return .removed }
        return reason().map(RowState.refused) ?? .available
    }

    /// Why the item cannot be removed, by the collector's own rules.
    func refusal(for id: NodeID) -> String? {
        guard isComplete, let snapshot else { return Self.unavailableReason }
        guard case .failure(let reason) = DiskEngine.Collection()
            .adding(id, from: snapshot, scanComplete: isComplete) else { return nil }
        return reason.errorDescription
    }

    /// The rows that can be moved to the Trash now.
    func removable(_ items: [SuggestedItem]) -> [SuggestedItem] {
        items.filter { rowState($0) == .available }
    }

    /// What removing all of them would free, counting nested items once.
    func removableBytes(_ items: [SuggestedItem]) -> UInt64 {
        batch(removable(items).map(\.id)).totalBytes
    }

    func canUndo(_ id: NodeID) -> Bool {
        guard let record = removal.records[id], record.method == .trash, record.trashed != nil,
              record.isInTrash, let base else { return false }
        // Its folder has to be back first.
        return !base.ancestors(of: id).dropLast().contains { removal.records[$0] != nil }
    }

    private func batch(_ ids: [NodeID]) -> DiskEngine.Collection {
        guard let snapshot else { return DiskEngine.Collection() }
        return ids.reduce(DiskEngine.Collection()) { batch, id in
            (try? batch.adding(id, from: snapshot, scanComplete: isComplete).get()) ?? batch
        }
    }

    // MARK: One click

    /// Moves these items to the Trash at once, under the collector's rules and the cleaner's checks.
    /// `check` runs immediately before the move, and nothing moves if it says no.
    func moveToTrash(_ ids: [NodeID], announce: Bool = false, turn: UUID? = nil,
                     check: @escaping @MainActor () async -> Bool = { true }) async {
        guard isComplete, collector.stage == .idle, !trash.isBusy, isReady(ids), !batch(ids).items.isEmpty else { return }
        let marked = Set(ids.filter { refusal(for: $0) == nil })
        mark(marked, busy: true)
        await serialised { [self] in
            guard await check() else { return mark(marked, busy: false) }
            let results = await collector.clean(batch(ids).items, method: .trash)
            let moved = results.filter { $0.error == nil }.map(\.item.id)
            if announce && !moved.isEmpty { removal.announced = moved }
            if !moved.isEmpty && removal.reminder == nil {
                removal.reminder = turn.map(RemovalLog.Reminder.turn) ?? (announce ? .bar : nil)
            }
            await finish(results, method: .trash)
            mark(marked, busy: false)
        }
    }

    // MARK: Undo

    /// Takes items back out of the Trash, folders before what was inside them.
    func undo(_ ids: [NodeID]) async {
        let wanted = ids.filter { removal.records[$0]?.method == .trash }
        guard collector.stage != .removing, !trash.isBusy, !wanted.isEmpty, isReady(wanted), let base else { return }
        let ordered = wanted.sorted { base.ancestors(of: $0).count < base.ancestors(of: $1).count }
        mark(Set(ordered), busy: true)
        await serialised { [self] in
            for id in ordered { await restore(id) }
            await rebuild()
            mark(Set(ordered), busy: false)
        }
    }

    /// Command-Z: the newest move to the Trash that can still be undone, wherever it was made.
    func undoLast() async {
        guard collector.stage == .idle, !trash.isBusy else { return }
        let scanned = removal.moves.last { $0.contains(where: canUndo) }
        var newest: [(at: ContinuousClock.Instant, undo: @MainActor () async -> Void)] = []
        if let scanned, let at = scanned.compactMap({ removal.movedAt[$0] }).max() {
            newest.append((at, { await self.undo(scanned) }))
        }
        if let at = uninstall.lastRemovedAt { newest.append((at, { await self.uninstall.undo() })) }
        for list in [leftovers, installers] {
            if let at = list.lastRemovedAt { newest.append((at, { await list.undo() })) }
        }
        await newest.max { $0.at < $1.at }?.undo()
    }

    private func restore(_ id: NodeID) async {
        guard canUndo(id), let record = removal.records[id], let trashed = record.trashed else { return }
        do {
            try await collector.cleaner.restore(record.item, from: trashed)
            trashMovedAt = .now
            removal.records[id] = nil
            removal.errors[id] = nil
            removal.moves = removal.moves.map { $0.filter { $0 != id } }.filter { !$0.isEmpty }
            removal.announced = nil
        } catch {
            removal.errors[id] = error.localizedDescription
            let failure = error as? RestoreError
            if failure == .emptied || failure == .replaced { removal.records[id]?.isInTrash = false }
        }
    }

    /// Notices a Trash that was emptied while the app was in the background.
    func checkTrash() {
        for (id, record) in removal.records where record.method == .trash && record.isInTrash {
            var info = stat()
            guard let path = record.trashed?.path, lstat(path, &info) != 0, errno == ENOENT else { continue }
            removal.records[id]?.isInTrash = false
            removal.errors[id] = RestoreError.emptied.errorDescription
        }
    }

    // MARK: Review

    /// Opens Review for these items. Nothing is removed by opening it.
    func reviewSuggestions(_ ids: [NodeID]) {
        guard isComplete, let snapshot else { return }
        collector.openReview(ids, from: snapshot, scanComplete: isComplete)
    }

    /// Deletes for good what was confirmed in Review.
    func confirmRemoval() async { await removeReviewed(.permanent) }

    /// Moves what is in Review to the Trash, which needs no second step because it can be undone.
    func moveReviewedToTrash() async { await removeReviewed(.trash) }

    private func removeReviewed(_ method: RemovalMethod) async {
        guard isComplete else { return }
        await serialised { [self] in
            let results = await collector.confirm(method)
            guard !results.isEmpty else { return }
            removal.announced = nil
            await finish(results, method: method)
        }
    }

    // MARK: Shared steps

    private func finish(_ results: [RemovalResult], method: RemovalMethod) async {
        for result in results {
            if let error = result.error {
                removal.errors[result.item.id] = error
            } else {
                removal.errors[result.item.id] = nil
                removal.records[result.item.id] = RemovalLog.Record(
                    item: result.item, method: method, trashed: result.trashed)
            }
        }
        let moved = results.filter { $0.error == nil && method == .trash }.map(\.item.id)
        if !moved.isEmpty { removal.moves.append(moved) }
        for id in moved { removal.movedAt[id] = .now }
        if !moved.isEmpty { trashMovedAt = .now }
        if results.contains(where: { $0.error == nil }) { await rebuild() }
    }

    private func isReady(_ ids: [NodeID]) -> Bool {
        let now = ContinuousClock.now
        return !ids.contains { id in
            removal.busy.contains(id) || removal.changed[id].map { now - $0 < removal.settle } == true
        }
    }

    private func mark(_ ids: Set<NodeID>, busy: Bool) {
        if busy {
            removal.busy.formUnion(ids)
            removal.announced = nil
        } else {
            removal.busy.subtract(ids)
        }
        for id in ids { removal.changed[id] = .now }
    }

    /// Runs one operation at a time, in the order they were asked for.
    private func serialised(_ work: @escaping @MainActor () async -> Void) async {
        let previous = removal.tail
        removal.pending += 1
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        removal.tail = task
        await task.value
        removal.pending -= 1
    }
}
