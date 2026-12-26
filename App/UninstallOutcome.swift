import DiskEngine
import Foundation

/// A ticked app and the files found for it.
struct UninstallGroup: Identifiable {
    let app: InstalledApp
    let certain: [RelatedItem]
    let possible: [RelatedItem]
    let admin: [RelatedItem]

    var id: String { app.path }

    init(app: InstalledApp, items: [RelatedItem]) {
        self.app = app
        certain = items.filter { !$0.needsAdministrator && $0.confidence == .certain }
        possible = items.filter { !$0.needsAdministrator && $0.confidence == .possible }
        admin = items.filter(\.needsAdministrator)
    }
}

/// What the last removal or undo did.
struct UninstallOutcome {
    struct Problem: Identifiable {
        let path: String
        let reason: String
        var id: String { path }
    }

    /// One app of a removal.
    struct Line: Identifiable {
        let id: String
        let name: String
        /// Where the app is now, which is in the Trash once it moved.
        let iconPath: String
        let files: Int
        /// Of the app and its files.
        let bytes: UInt64
        /// Why it was not moved. Nil if it was.
        let reason: String?
    }

    let restored: Bool
    /// The apps in the order they were moved. Empty after an undo.
    private(set) var lines: [Line] = []
    private(set) var apps = 0
    /// Files and folders other than the apps.
    private(set) var files = 0
    private(set) var bytes: UInt64 = 0
    /// Files that stayed although their app moved, or what could not be put back.
    let problems: [Problem]

    var movedSomething: Bool { apps + files > 0 }

    /// Whether something stayed only because Finder may not be controlled.
    var needsAutomation: Bool {
        let refused = FinderError.notAllowed.errorDescription
        return lines.contains { $0.reason == refused } || problems.contains { $0.reason == refused }
    }

    init(report: UninstallReport, apps selected: [InstalledApp], items: [RelatedItem], sizes: [String: UInt64]) {
        restored = false
        let results = Dictionary(report.results.map { ($0.item.path, $0) }, uniquingKeysWith: { first, _ in first })
        let skipped = Dictionary(report.skipped.map { ($0.path, $0.reason) }, uniquingKeysWith: { first, _ in first })
        let failed: (String) -> String? = { path in
            guard let result = results[path] else { return skipped[path] ?? "It was not moved." }
            return result.error
        }
        let byOwner = Dictionary(grouping: items) { $0.owners.first ?? "" }
        lines = selected.map { app in
            let moved = (byOwner[app.path] ?? []).filter { failed($0.path) == nil }
            return Line(id: app.path, name: app.name, iconPath: results[app.path]?.trashed?.path ?? app.path,
                        files: moved.count, bytes: moved.reduce(sizes[app.path] ?? 0) { $0 + $1.bytes },
                        reason: failed(app.path))
        }
        let gone = Set(lines.filter { $0.reason == nil }.map(\.id))
        let moved = items.filter { failed($0.path) == nil }
        apps = gone.count
        files = moved.count
        bytes = moved.reduce(selected.filter { gone.contains($0.path) }.reduce(0) { $0 + (sizes[$1.path] ?? 0) }) {
            $0 + $1.bytes
        }
        // The files of an app that stayed need no line of their own.
        problems = items.filter { $0.owners.allSatisfy(gone.contains) }.compactMap { item in
            failed(item.path).map { Problem(path: item.path, reason: $0) }
        }
    }

    init(restored report: UninstallReport, failed: [SkippedRemoval]) {
        restored = true
        files = report.results.filter { $0.error == nil }.count - failed.count
        problems = failed.map { Problem(path: $0.path, reason: $0.reason) }
    }

    var title: String {
        if restored { return "Put back \(Format.count(files, "item"))" }
        if !movedSomething { return "Nothing was moved" }
        return apps == lines.count ? "Moved \(Format.count(apps, "app")) to the Trash"
            : "Moved \(apps) of \(Format.count(lines.count, "app")) to the Trash"
    }

    var detail: String? {
        guard !restored, movedSomething else { return nil }
        return "\(Format.count(files, "file")) went with them, \(Format.bytes(bytes)) in all. "
            + "Space is freed when you empty the Trash."
    }
}

extension UninstallReport {
    /// Whether anything of this removal can still be put back.
    var isStillInTrash: Bool {
        results.contains { result in
            guard result.error == nil, let path = result.trashed?.path else { return false }
            var info = stat()
            return lstat(path, &info) == 0 || errno != ENOENT
        }
    }
}
