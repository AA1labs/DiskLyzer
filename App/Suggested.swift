import DiskEngine
import DiskInsight

/// A proposed item that the scan knows. Everything comes from the scan.
struct SuggestedItem: Identifiable, Sendable {
    let id: NodeID
    /// The root first and the item last, to tell when a folder above it was removed.
    let trail: [NodeID]
    let name: String
    let path: String
    let bytes: UInt64
    let verdict: Verdict?
}

/// The proposals of one answer, in the order the answer makes them.
struct SuggestionList: Sendable {
    let asked: [Suggestion]
    /// One for each proposal. Nil where it names nothing in the scan.
    let rows: [SuggestedItem?]

    /// Each found item once.
    var items: [SuggestedItem] {
        var seen: Set<NodeID> = []
        return rows.compactMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    var missing: Int {
        Set(zip(asked, rows).filter { $0.1 == nil }.map { Array($0.0.path.utf8) }).count
    }

    /// Exact names only, walked down from the item the question was about.
    static func resolve(_ suggestions: [Suggestion], from node: NodeID, in snapshot: DiskSnapshot) -> SuggestionList {
        let rows = suggestions.map { suggestion -> SuggestedItem? in
            var id = node
            for name in suggestion.components {
                guard let child = snapshot.child(of: id, named: name) else { return nil }
                id = child
            }
            guard let info = snapshot.info(id) else { return nil }
            return SuggestedItem(
                id: id, trail: snapshot.ancestors(of: id), name: info.name, path: suggestion.path,
                bytes: info.bytes, verdict: info.assessment?.verdict)
        }
        return SuggestionList(asked: suggestions, rows: rows)
    }
}
