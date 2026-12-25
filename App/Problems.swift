import DiskEngine
import Foundation

/// A problem row's details, kept as they were so that a trashed item can still offer Undo.
struct ExpandedProblem {
    let item: SuggestedItem
    let info: NodeInfo
    /// Its place in the list.
    let index: Int
    /// Nil when it cannot be written exactly.
    let location: String?
}

/// The nearest parent folders that tell items of one name apart.
enum ShortLocation {
    /// `trail` holds the names from the scanned folder down to the item itself.
    static func all(_ items: [(id: NodeID, trail: [String])]) -> [NodeID: String] {
        var result: [NodeID: String] = [:]
        for group in Dictionary(grouping: items, by: { $0.trail.last ?? "" }).values {
            var pending = group.map { (id: $0.id, parents: Array($0.trail.dropLast())) }
            var depth = 1
            while !pending.isEmpty {
                let shared = Dictionary(grouping: pending) { $0.parents.suffix(depth).joined(separator: "/") }
                pending = []
                for (suffix, found) in shared {
                    if found.count == 1 || found.allSatisfy({ $0.parents.count <= depth }) {
                        for one in found { result[one.id] = suffix }
                    } else {
                        pending += found
                    }
                }
                depth += 1
            }
        }
        return result
    }
}

extension AppModel {
    static let analysisQuestion = "Why is this using space, what is it for, and is it safe to delete?"

    /// The flagged folders, and the expanded one while it is in the Trash or deleted.
    var problemRows: [NodeInfo] {
        var rows = map.problems
        if let expanded = expandedProblem, removal.records[expanded.info.id] != nil,
           !rows.contains(where: { $0.id == expanded.info.id }) {
            rows.insert(expanded.info, at: min(expanded.index, rows.count))
        }
        return rows
    }

    var looksInside: Bool {
        get { lookInsideTarget == target }
        set { lookInsideTarget = newValue ? target : nil }
    }

    func expandSelection() {
        // Removing an item clears the selection, but its row stays to offer Undo.
        if selection == nil, let expanded = expandedProblem, removal.records[expanded.info.id] != nil { return }
        guard selection != expandedProblem?.info.id else { return }
        expandedProblem = tab == .problems ? selection.flatMap(expansion) : nil
    }

    func toggleProblem(_ id: NodeID) {
        expandedProblem = expandedProblem?.info.id == id ? nil : expansion(id)
    }

    private func expansion(_ id: NodeID) -> ExpandedProblem? {
        guard let snapshot, let info = snapshot.info(id) else { return nil }
        let path = snapshot.path(of: id)
        let location = path.map { ($0 as NSString).abbreviatingWithTildeInPath }
        let item = SuggestedItem(
            id: id, trail: snapshot.ancestors(of: id), name: info.name, path: location ?? info.name,
            bytes: info.bytes, verdict: info.assessment?.verdict)
        let index = map.problems.firstIndex { $0.id == id } ?? map.problems.count
        return ExpandedProblem(item: item, info: info, index: index, location: location)
    }

    /// Asks the chosen assistant about this item. Only the button calls it.
    func analyze(_ id: NodeID) {
        guard isComplete, !ask.isRunning, snapshot?.info(id) != nil else { return }
        let inside = target == id && looksInside
        askAbout(id)
        send(Self.analysisQuestion, lookInside: inside)
    }

    /// Enters a folder, or shows the folder that holds a file.
    func showInChart(_ id: NodeID) {
        guard let info = snapshot?.info(id) else { return }
        if info.kind == .folder {
            enter(id)
        } else {
            enter(info.parent ?? 0)
            selection = id
        }
    }
}
