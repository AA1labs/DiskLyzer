import DiskEngine
import Foundation
import Observation

struct DuplicateCopy: Identifiable, Sendable {
    let id: NodeID
    let trail: [NodeID]
    let name: String
    /// The folder it is in.
    let location: String
    let modified: Date
    /// Why it cannot be ticked.
    let refusal: String?
}

struct DuplicateRow: Identifiable, Sendable {
    let group: DuplicateGroup
    let copies: [DuplicateCopy]
    let title: String
    let freeable: UInt64
    var id: Data { group.id }

    init(_ group: DuplicateGroup, in snapshot: DiskSnapshot) {
        self.group = group
        freeable = group.reclaimableBytes
        copies = group.files.map { file in
            var refusal: String?
            if case .failure(let reason) = DiskEngine.Collection()
                .adding(file.id, from: snapshot, scanComplete: true) {
                refusal = reason.errorDescription
            }
            let folder = (file.path as NSString).deletingLastPathComponent
            return DuplicateCopy(
                id: file.id, trail: snapshot.ancestors(of: file.id), name: (file.path as NSString).lastPathComponent,
                location: (folder as NSString).abbreviatingWithTildeInPath, modified: file.modified, refusal: refusal)
        }
        var seen: Set<String> = []
        title = copies.map(\.name).filter { seen.insert($0).inserted }.map(DisplayText.escaped)
            .joined(separator: ", ")
    }
}

/// The duplicate search of one folder and what is ticked in it. It reads only when asked.
@Observable @MainActor final class DuplicatesModel {
    enum Phase { case idle, searching, stopped, done }
    typealias Find = @Sendable (DiskSnapshot, NodeID) -> AsyncStream<DuplicateEvent>

    private(set) var phase = Phase.idle
    private(set) var rows: [DuplicateRow] = []
    private(set) var progress: DuplicateProgress?
    private(set) var skipped: DuplicateSkips?
    private(set) var ticked: Set<NodeID> = []
    /// Why something was not ticked or moved, by group.
    private(set) var notes: [Data: String] = [:]
    /// What was moved to the Trash from here.
    private(set) var moved: [NodeID] = []
    /// The copies on their way to the Trash, one group after another.
    var moving: TrashMove?
    var isMoving: Bool { moving != nil }
    /// Changes when the search is thrown away, so that a move under way stops.
    private(set) var generation = 0
    private(set) var task: Task<Void, Never>?
    private let find: Find

    init(find: @escaping Find = { DuplicateFinder().find(in: $0, scope: $1) }) {
        self.find = find
    }

    func start(_ snapshot: DiskSnapshot, scope: NodeID) {
        guard phase != .searching, !isMoving else { return }
        reset()
        phase = .searching
        let events = find(snapshot, scope)
        task = Task { [weak self] in
            for await event in events {
                if Task.isCancelled { return }
                self?.receive(event, in: snapshot)
            }
        }
    }

    /// Keeps what was found so far.
    func stop() {
        guard phase == .searching else { return }
        task?.cancel()
        phase = .stopped
    }

    func reset() {
        task?.cancel()
        generation += 1
        phase = .idle
        rows = []
        progress = nil
        skipped = nil
        ticked = []
        notes = [:]
        moved = []
    }

    private func receive(_ event: DuplicateEvent, in snapshot: DiskSnapshot) {
        switch event {
        case .progress(let now):
            progress = now
            skipped = now.skipped
        case .group(let group):
            rows.append(DuplicateRow(group, in: snapshot))
        case .finished(let report):
            let known = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            rows = report.groups.compactMap { known[$0.id] }
            skipped = report.skipped
            phase = .done
        }
    }

    // MARK: Ticking

    /// The ticked copies of a group that are still there.
    func chosen(in row: DuplicateRow, gone: Set<NodeID>) -> Set<NodeID> {
        ticked.intersection(row.copies.map(\.id)).subtracting(gone)
    }

    /// `gone` are the copies that are no longer in place. They count as not kept.
    func toggle(_ id: NodeID, in row: DuplicateRow, gone: Set<NodeID>) {
        notes[row.id] = nil
        if ticked.remove(id) != nil { return }
        guard !gone.contains(id), row.copies.contains(where: { $0.id == id && $0.refusal == nil }) else { return }
        do {
            try row.group.checkSelection(chosen(in: row, gone: gone).union(gone).union([id]))
            ticked.insert(id)
        } catch {
            notes[row.id] = error.localizedDescription
        }
    }

    /// Ticks every copy that is there but the newest, or the oldest.
    func keep(newest: Bool, in row: DuplicateRow, gone: Set<NodeID>) {
        let there = row.copies.filter { !gone.contains($0.id) }
            .sorted { ($0.modified, $0.id) < ($1.modified, $1.id) }
        guard let kept = newest ? there.last : there.first else { return }
        notes[row.id] = nil
        ticked.subtract(row.copies.map(\.id))
        ticked.formUnion(there.filter { $0.id != kept.id && $0.refusal == nil }.map(\.id))
    }

    func note(_ row: Data, _ text: String) { notes[row] = text }

    /// After a move: forgets ticks on what went, and unticks a group that would have no copy left.
    func settle(_ row: DuplicateRow, moved: Set<NodeID>, gone: Set<NodeID>) {
        self.moved += moved.filter { !self.moved.contains($0) }
        ticked.subtract(gone)
        if chosen(in: row, gone: gone).union(gone).count >= row.copies.count {
            ticked.subtract(row.copies.map(\.id))
        }
    }
}
