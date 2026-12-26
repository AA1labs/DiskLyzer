import Foundation
import Testing
@testable import DiskEngine

/// A scanner for rescan tests. The limit on changed folders is off, as fixtures are small.
func rescanner(limit: Double = 1, uncertain: UInt64 = 50_000_000) -> DiskScanner {
    var scanner = DiskScanner(workers: 4, protected: .none)
    scanner.environment.changeLimit = limit
    scanner.environment.uncertainLimit = uncertain
    return scanner
}

func changes(_ fx: Fixture, _ folders: [String], subtrees: [String] = []) -> ScanChanges {
    ScanChanges(folders: folders.map { fx.path($0) }, subtrees: subtrees.map { fx.path($0) })
}

func rescan(_ old: DiskSnapshot, _ changes: ScanChanges,
            with scanner: DiskScanner = rescanner()) async throws -> DiskSnapshot {
    var last: ScanUpdate?
    for try await update in scanner.rescan(from: old, changes: changes) { last = update }
    let update = try #require(last)
    #expect(update.isComplete)
    return update.snapshot
}

/// Everything about every node that does not depend on which name of a shared file came first.
func outline(_ snapshot: DiskSnapshot) -> [String] {
    var out: [String] = []
    var queue: [(NodeID, String)] = [(0, "")]
    while let (id, path) = queue.popLast() {
        let node = snapshot.nodes[Int(id)]
        out.append("\(path) allocated \(node.allocated) files \(node.files) folders \(node.folders) "
            + "modified \(node.modified) flags \(node.flags.rawValue) category \(node.category?.rawValue ?? "-")")
        for child in snapshot.children(of: id) { queue.append((child.id, path + "/" + child.name)) }
    }
    return out.sorted()
}

/// The rescan must say what a full scan of the same folder says now.
func expectEqualsFull(_ result: DiskSnapshot, _ fx: Fixture, _ note: String = "",
                      sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let full = try await lastSnapshot(rescanner(), result.rootPath)
    let (a, b) = (outline(result), outline(full))
    let differences = Set(a).symmetricDifference(b).sorted()
    #expect(differences.isEmpty, "\(note) \(differences.prefix(8))", sourceLocation: sourceLocation)
    #expect(result.info(0)?.bytes == full.info(0)?.bytes, "\(note) total", sourceLocation: sourceLocation)
    #expect(result.unreadableCount == full.unreadableCount, "\(note)", sourceLocation: sourceLocation)
}
