import DiskEngine
import Foundation
import Observation

/// The chosen items and the steps to remove them. Only the user's clicks move it forward.
@Observable @MainActor final class CollectorModel {
    enum Stage: Equatable { case idle, review, confirmTrash, confirmPermanent, removing, results }

    private(set) var collection = DiskEngine.Collection()
    /// Suggested items under review. The collector's own content waits beside them.
    private(set) var suggested: DiskEngine.Collection?
    private(set) var refusal: String?
    private(set) var stage = Stage.idle
    private(set) var results: [RemovalResult] = []
    private let cleaner: Cleaner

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

    /// Asks for confirmation. Nothing is removed here.
    func request(_ method: RemovalMethod) {
        guard stage == .review else { return }
        stage = method == .trash ? .confirmTrash : .confirmPermanent
    }

    func back() {
        if stage == .confirmTrash || stage == .confirmPermanent { stage = .review }
    }

    /// Removes what was confirmed and returns the ids that are gone. The method is not kept.
    func confirm() async -> [NodeID] {
        let method: RemovalMethod
        switch stage {
        case .confirmTrash: method = .trash
        case .confirmPermanent: method = .permanent
        default: return []
        }
        stage = .removing
        results = await cleaner.remove(reviewed.items, method: method)
        let gone = results.filter { $0.error == nil }.map(\.item.id)
        collection = gone.reduce(collection) { $0.removing($1) }
        suggested = suggested.map { gone.reduce($0) { $0.removing($1) } }
        stage = .results
        return gone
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
