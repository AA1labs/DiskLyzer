import DiskEngine
import Foundation
import Observation

/// The chosen items and the steps to remove them. Only the user's clicks move it forward.
@Observable @MainActor final class CollectorModel {
    enum Stage: Equatable { case idle, review, confirmTrash, confirmPermanent, removing, results }

    private(set) var collection = DiskEngine.Collection()
    private(set) var refusal: String?
    private(set) var stage = Stage.idle
    private(set) var results: [RemovalResult] = []
    private let cleaner: Cleaner

    var isReviewing: Bool {
        get { stage != .idle }
        set { if !newValue { close() } }
    }

    var checkFirstCount: Int { collection.items.filter { $0.assessment?.verdict == .checkFirst }.count }
    var unrecognisedCount: Int { collection.items.filter { $0.assessment == nil }.count }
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
        collection = collection.removing(id)
        if collection.items.isEmpty && (stage == .review) { close() }
    }

    func clearRefusal() { refusal = nil }

    func openReview() {
        guard stage == .idle, !collection.items.isEmpty else { return }
        stage = .review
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
        results = await cleaner.remove(collection.items, method: method)
        let gone = results.filter { $0.error == nil }.map(\.item.id)
        collection = gone.reduce(collection) { $0.removing($1) }
        stage = .results
        return gone
    }

    func close() {
        guard stage != .removing else { return }
        stage = .idle
    }

    func reset() {
        guard stage != .removing else { return }
        collection = DiskEngine.Collection()
        refusal = nil
        results = []
        stage = .idle
    }
}
