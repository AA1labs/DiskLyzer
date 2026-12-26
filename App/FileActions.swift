import DiskEngine
import Foundation

/// What the Large Files and Duplicates screens do, through the same removal path as the rest.
extension AppModel {
    /// Lists the largest files again, when that list is the one on screen.
    func refreshFiles() {
        guard viewMode == .largeFiles, isComplete, let snapshot, let base else { return }
        files.refresh(snapshot: snapshot, base: base, scope: navigation.current,
                      removed: Array(removal.records.keys))
    }

    func fileState(_ row: FileRow) -> RowState {
        rowState(id: row.id, trail: row.trail) { isComplete ? row.blocked : Self.unavailableReason }
    }

    /// The row's button. A file that cannot go on its own stays.
    func trashFile(_ id: NodeID) async {
        guard files.blocked(id) == nil else { return }
        await moveToTrash([id])
    }

    // MARK: Duplicates

    func findDuplicates() {
        guard isComplete, let snapshot else { return }
        duplicates.start(snapshot, scope: navigation.current)
    }

    func copyState(_ copy: DuplicateCopy) -> RowState {
        rowState(id: copy.id, trail: copy.trail) { copy.refusal }
    }

    private func gone(in row: DuplicateRow) -> Set<NodeID> {
        Set(row.copies.filter { copyState($0).isGone }.map(\.id))
    }

    /// Whether ticking this one would leave no copy.
    func isLastCopy(_ copy: DuplicateCopy, in row: DuplicateRow) -> Bool {
        guard !duplicates.ticked.contains(copy.id) else { return false }
        let taken = duplicates.chosen(in: row, gone: gone(in: row)).union(gone(in: row))
        return !copyState(copy).isGone && taken.count == row.copies.count - 1
    }

    func toggleCopy(_ id: NodeID, in row: DuplicateRow) {
        duplicates.toggle(id, in: row, gone: gone(in: row))
    }

    func keep(newest: Bool, in row: DuplicateRow) {
        duplicates.keep(newest: newest, in: row, gone: gone(in: row))
    }

    /// What was moved from the duplicates and can still be brought back.
    var duplicatesInTrash: [NodeID] { duplicates.moved.filter(canUndo) }

    func moveDuplicates() async {
        await move(duplicates.rows.compactMap { row in
            let chosen = duplicates.chosen(in: row, gone: gone(in: row))
            return chosen.isEmpty ? nil : (row, chosen)
        })
    }

    /// One copy, from its menu. The same rules apply as to the ticked ones.
    func moveDuplicate(_ id: NodeID, in row: DuplicateRow) async {
        guard !gone(in: row).contains(id) else { return }
        await move([(row, [id])])
    }

    private func move(_ plan: [(row: DuplicateRow, chosen: Set<NodeID>)]) async {
        guard !duplicates.isMoving, isComplete, collector.stage == .idle, !plan.isEmpty else { return }
        duplicates.moving = TrashMove(
            items: plan.reduce(0) { $0 + $1.chosen.count },
            bytes: plan.reduce(0) { $0 + $1.row.group.size * UInt64($1.chosen.count) }, steps: plan.count)
        defer { duplicates.moving = nil }
        let generation = duplicates.generation
        for (row, chosen) in plan where generation == duplicates.generation {
            await moveToTrash(Array(chosen)) { [weak self] in
                await self?.verify(row, chosen, generation: generation) ?? false
            }
            guard generation == duplicates.generation else { return }
            let went = chosen.filter { removal.records[$0] != nil }
            duplicates.settle(row, moved: went, gone: gone(in: row))
            duplicates.moving?.done += 1
        }
    }

    /// Reads the group again, immediately before its copies move.
    private func verify(_ row: DuplicateRow, _ chosen: Set<NodeID>, generation: Int) async -> Bool {
        do {
            try row.group.checkSelection(chosen.union(gone(in: row)))
            try await row.group.verifyRemoval(of: chosen)
            return generation == duplicates.generation
        } catch {
            if generation == duplicates.generation { duplicates.note(row.id, error.localizedDescription) }
            return false
        }
    }
}
