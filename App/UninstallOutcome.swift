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

    let restored: Bool
    var apps = 0
    /// Files and folders other than the apps.
    var files = 0
    var bytes: UInt64 = 0
    let problems: [Problem]

    init(report: UninstallReport, apps selected: [InstalledApp], sizes: [String: UInt64]) {
        restored = false
        let bundles = Set(selected.map(\.path))
        for result in report.results where result.error == nil {
            if bundles.contains(result.item.path) {
                apps += 1
                bytes += sizes[result.item.path] ?? 0
            } else {
                files += 1
                bytes += result.item.bytes
            }
        }
        problems = report.results.compactMap { result in
            result.error.map { Problem(path: result.item.path, reason: $0) }
        } + report.skipped.map { Problem(path: $0.path, reason: $0.reason) }
    }

    init(restored report: UninstallReport, failed: [SkippedRemoval]) {
        restored = true
        files = report.results.filter { $0.error == nil }.count - failed.count
        problems = failed.map { Problem(path: $0.path, reason: $0.reason) }
    }

    var title: String {
        if restored { return "Put back \(Format.count(files, "item"))." }
        if apps + files == 0 { return "Nothing was moved." }
        return "Moved \(Format.count(apps, "app")) and \(Format.count(files, "file")) to the Trash "
            + "(\(Format.bytes(bytes)))."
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
