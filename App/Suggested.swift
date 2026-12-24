import DiskEngine
import DiskInsight

/// A proposed item that the scan knows. Everything but the reason comes from the scan.
struct SuggestedItem: Identifiable, Sendable {
    let id: NodeID
    /// The root first and the item last, to tell when a folder above it was removed.
    let trail: [NodeID]
    let name: String
    let path: String
    let reason: String
    let bytes: UInt64
    let verdict: Verdict?
}

/// The proposals of one answer.
struct SuggestionList: Sendable {
    let items: [SuggestedItem]
    /// Proposals that name nothing in the scan.
    let missing: Int

    /// Exact names only, walked down from the item the question was about.
    static func resolve(_ suggestions: [Suggestion], from node: NodeID, in snapshot: DiskSnapshot) -> SuggestionList {
        let items = suggestions.compactMap { suggestion -> SuggestedItem? in
            var id = node
            for name in suggestion.components {
                guard let child = snapshot.child(of: id, named: name) else { return nil }
                id = child
            }
            guard let info = snapshot.info(id) else { return nil }
            return SuggestedItem(
                id: id, trail: snapshot.ancestors(of: id), name: info.name, path: suggestion.path,
                reason: suggestion.reason, bytes: info.bytes, verdict: info.assessment?.verdict)
        }
        return SuggestionList(items: items, missing: suggestions.count - items.count)
    }
}

enum RemovalOutcome: Equatable, Sendable {
    case trashed, deleted
    case failed(String)
}

enum SuggestionState: Equatable {
    case available
    case refused(String)
    /// Still there after an attempt to remove it, so it can be tried again.
    case failed(String)
    case trashed, deleted, removed

    var isGone: Bool { self == .trashed || self == .deleted || self == .removed }
}

extension AppModel {
    func state(of item: SuggestedItem) -> SuggestionState {
        guard let snapshot, snapshot.info(item.id) != nil else {
            // It may have gone with a folder above it.
            let outcome = item.trail.reversed().lazy.compactMap { self.removals[$0] }
                .first { $0 == .trashed || $0 == .deleted }
            return outcome == .trashed ? .trashed : outcome == .deleted ? .deleted : .removed
        }
        if case .failure(let refusal) = DiskEngine.Collection()
            .adding(item.id, from: snapshot, scanComplete: isComplete) {
            return .refused(refusal.errorDescription ?? "It cannot be removed.")
        }
        if case .failed(let error) = removals[item.id] { return .failed(error) }
        return .available
    }

    /// The rows that can be deleted now.
    func removable(_ items: [SuggestedItem]) -> [SuggestedItem] {
        items.filter {
            switch state(of: $0) {
            case .available, .failed: true
            default: false
            }
        }
    }

    /// What deleting all of them would free, counting nested items once.
    func removableBytes(_ items: [SuggestedItem]) -> UInt64 {
        guard let snapshot else { return 0 }
        return removable(items).reduce(DiskEngine.Collection()) { batch, item in
            (try? batch.adding(item.id, from: snapshot, scanComplete: isComplete).get()) ?? batch
        }.totalBytes
    }

    /// Opens Review for these items. Nothing is removed until it is confirmed there.
    func reviewSuggestions(_ ids: [NodeID]) {
        guard let snapshot else { return }
        collector.openReview(ids, from: snapshot, scanComplete: isComplete)
    }
}
