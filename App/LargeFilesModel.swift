import DiskEngine
import Foundation
import Observation

/// One of the largest files, with everything its row shows.
struct FileRow: Identifiable, Sendable {
    let id: NodeID
    /// The root first and the file last, to tell when a folder above it was removed.
    let trail: [NodeID]
    let name: String
    let location: String
    let bytes: UInt64
    let modified: Date?
    /// Why it cannot be removed on its own.
    let blocked: String?
    /// The package that holds it, to reveal instead.
    let packagePath: String?
}

/// The largest files at or below one folder.
@Observable @MainActor final class LargeFilesModel {
    nonisolated static let limit = 500

    private(set) var rows: [FileRow] = []
    /// The rows that match the filter.
    private(set) var visible: [FileRow] = []
    private(set) var isLoading = false
    private(set) var task: Task<Void, Never>?
    var filter = "" { didSet { apply() } }
    private var scope: NodeID?

    /// `removed` are kept in the list, so that their rows can offer Undo.
    func refresh(snapshot: DiskSnapshot, base: DiskSnapshot, scope: NodeID, removed: [NodeID]) {
        task?.cancel()
        if scope != self.scope {
            rows = []
            visible = []
        }
        self.scope = scope
        isLoading = true
        task = Task { [weak self] in
            let found = await Task.detached {
                Self.list(snapshot: snapshot, base: base, scope: scope, removed: removed)
            }.value
            if !Task.isCancelled { self?.show(found) }
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        scope = nil
        rows = []
        visible = []
        filter = ""
        isLoading = false
    }

    func blocked(_ id: NodeID) -> String? { rows.first { $0.id == id }?.blocked }

    private func show(_ found: [FileRow]) {
        rows = found
        isLoading = false
        apply()
    }

    private func apply() {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        visible = wanted.isEmpty ? rows : rows.filter { $0.name.localizedCaseInsensitiveContains(wanted) }
    }

    nonisolated private static func list(snapshot: DiskSnapshot, base: DiskSnapshot, scope: NodeID,
                                         removed: [NodeID]) -> [FileRow] {
        var found = snapshot.largestFiles(in: scope, limit: limit)
        found += removed.compactMap { id in
            guard snapshot.info(id) == nil, let info = base.info(id), info.kind == .file,
                  base.ancestors(of: id).contains(scope) else { return nil }
            return info
        }
        found.sort { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        let trails = found.map { base.ancestors(of: $0.id) }
        let locations = ShortLocation.all(zip(found, trails).map { info, trail in
            (info.id, trail.compactMap { base.info($0)?.name })
        })
        return zip(found, trails).map { info, trail in
            row(info, trail: trail, location: locations[info.id] ?? "", in: base)
        }
    }

    nonisolated private static func row(_ info: NodeInfo, trail: [NodeID], location: String,
                                        in base: DiskSnapshot) -> FileRow {
        let package = base.enclosingPackage(of: info.id)
        var blocked: String?
        if let package, let name = base.info(package)?.name {
            blocked = "Part of \(DisplayText.escaped(name)). Removing one file would damage it."
        } else if base.isInProtectedPlace(info.id) {
            blocked = "In a protected place or a Git repository, so it cannot be removed on its own."
        } else if case .failure(let reason) = DiskEngine.Collection()
            .adding(info.id, from: base, scanComplete: true) {
            blocked = reason.errorDescription
        }
        return FileRow(id: info.id, trail: trail, name: info.name, location: location, bytes: info.bytes,
                       modified: info.modified, blocked: blocked, packagePath: package.flatMap(base.path))
    }
}
