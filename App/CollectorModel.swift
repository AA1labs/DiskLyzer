import DiskEngine
import Foundation
import Observation

/// The chosen items and the steps to remove them. Only the user's clicks move it forward.
@Observable @MainActor final class CollectorModel {
    enum Stage: Equatable { case idle, review, confirmPermanent, removing, results }

    private(set) var collection = DiskEngine.Collection()
    /// Suggested items under review. The collector's own content waits beside them.
    private(set) var suggested: DiskEngine.Collection?
    private(set) var refusal: String?
    private(set) var stage = Stage.idle
    private(set) var results: [RemovalResult] = []
    let cleaner: Cleaner

    var isReviewing: Bool {
        get { stage != .idle }
        set { if !newValue { close() } }
    }

    /// What the Review sheet shows and what a confirmation removes.
    var reviewed: DiskEngine.Collection { suggested ?? collection }
    var checkFirstCount: Int { reviewed.items.filter { $0.assessment?.verdict == .checkFirst }.count }
    var unrecognisedCount: Int { reviewed.items.filter { $0.assessment == nil }.count }
    var hasPartialFailure: Bool { results.contains(where: \.isPartial) }

    init(cleaner: Cleaner) {
        self.cleaner = cleaner
    }

    func add(_ id: NodeID, from snapshot: DiskSnapshot, scanComplete: Bool) {
        guard stage == .idle else { return }
        switch collection.adding(id, from: snapshot, scanComplete: scanComplete) {
        case .success(let next):
            collection = next
            refusal = nil
        case .failure(let reason):
            refusal = reason.errorDescription
        }
    }

    func drop(_ id: NodeID) {
        if let suggested {
            self.suggested = suggested.removing(id)
        } else {
            collection = collection.removing(id)
        }
        if reviewed.items.isEmpty && (stage == .review) { close() }
    }

    func clearRefusal() { refusal = nil }

    func contains(_ id: NodeID) -> Bool { collection.items.contains { $0.id == id } }

    func clear() {
        guard stage == .idle else { return }
        collection = DiskEngine.Collection()
        refusal = nil
    }

    func openReview() {
        guard stage == .idle, !collection.items.isEmpty else { return }
        stage = .review
    }

    /// Reviews exactly these items, under the same rules as collecting them.
    func openReview(_ ids: [NodeID], from snapshot: DiskSnapshot, scanComplete: Bool) {
        guard stage == .idle else { return }
        let batch = ids.reduce(DiskEngine.Collection()) { batch, id in
            (try? batch.adding(id, from: snapshot, scanComplete: scanComplete).get()) ?? batch
        }
        guard !batch.items.isEmpty else { return }
        suggested = batch
        stage = .review
    }

    /// Takes the collected items again from a tree that something was removed from, so that their
    /// sizes are right and those that are gone drop out.
    func refresh(from snapshot: DiskSnapshot) {
        collection = collection.items.reduce(DiskEngine.Collection()) { next, item in
            (try? next.adding(item.id, from: snapshot, scanComplete: true).get()) ?? next
        }
    }

    /// Asks to delete for good. Nothing is removed here.
    func requestPermanent() {
        guard stage == .review else { return }
        stage = .confirmPermanent
    }

    func back() {
        if stage == .confirmPermanent { stage = .review }
    }

    /// Removes what is under review: to the Trash from the list itself, or for good once confirmed.
    func confirm(_ method: RemovalMethod) async -> [RemovalResult] {
        guard stage == (method == .trash ? .review : .confirmPermanent) else { return [] }
        stage = .removing
        results = await clean(reviewed.items, method: method)
        let gone = results.filter { $0.error == nil }.map(\.item.id)
        suggested = suggested.map { gone.reduce($0) { $0.removing($1) } }
        stage = .results
        return results
    }

    /// The one place that removes anything.
    func clean(_ items: [CollectedItem], method: RemovalMethod) async -> [RemovalResult] {
        let results = await cleaner.remove(items, method: method)
        collection = results.filter { $0.error == nil }.reduce(collection) { $0.removing($1.item.id) }
        return results
    }

    func close() {
        guard stage != .removing else { return }
        suggested = nil
        stage = .idle
    }

    func reset() {
        guard stage != .removing else { return }
        collection = DiskEngine.Collection()
        suggested = nil
        refusal = nil
        results = []
        stage = .idle
    }
}
