import Foundation

/// Something that was deliberately not moved.
public struct SkippedRemoval: Sendable, Hashable {
    public let path: String
    public let reason: String
}

public struct UninstallReport: Sendable {
    /// What the cleaner tried, apps first. `trashed` is where each one can be restored from.
    public let results: [RemovalResult]
    public let skipped: [SkippedRemoval]
}

/// Moves apps and their ticked files to the Trash through `Cleaner`. Apps that need an
/// administrator go through Finder instead, which asks for the password.
public struct Uninstaller: Sendable {
    let cleaner: Cleaner
    let roots: AppRoots
    let protected: ProtectedPaths?
    /// Nil where nothing was ever moved by Finder.
    let mover: PrivilegedMover?
    /// Where Finder puts what it trashes.
    let trash: String

    public init(cleaner: Cleaner = Cleaner(), roots: AppRoots = .standard,
                mover: PrivilegedMover? = .finder, trash: String = NSHomeDirectory() + "/.Trash") {
        self.cleaner = cleaner
        self.roots = roots
        self.mover = mover
        self.trash = trash
        protected = nil
    }

    init(cleaner: Cleaner, roots: AppRoots, protected: ProtectedPaths, mover: PrivilegedMover,
         trash: String) {
        self.cleaner = cleaner
        self.roots = roots
        self.protected = protected
        self.mover = mover
        self.trash = trash
    }

    /// Bundles go first: this user's own one by one, then the rest in one call to Finder. An item
    /// stays unless every app that owns it has gone. `progress` hears how many apps are over and
    /// what moves next, which is nil for the items.
    public func remove(apps: [InstalledApp], items: [RelatedItem],
                       progress: @Sendable (Int, String?) -> Void = { _, _ in }) async -> UninstallReport {
        let rules = protected ?? .system
        let admin = apps.filter { requiresAdministrator($0.path) }
        let own = apps.filter { !admin.contains($0) }
        var moved: [String: RemovalResult] = [:]
        var skipped: [SkippedRemoval] = []
        for (index, app) in own.enumerated() {
            progress(index, app.name)
            if let reason = refusal(app, rules) {
                skipped.append(SkippedRemoval(path: app.path, reason: reason))
                continue
            }
            moved[app.path] = await move(app.path, app.bytes ?? 0, app.identity)
        }
        if !admin.isEmpty {
            progress(own.count, admin.count == 1 ? admin[0].name : "\(admin.count) apps with Finder")
            let batch = await moveWithFinder(admin, rules)
            moved.merge(batch.results.map { ($0.item.path, $0) }) { first, _ in first }
            skipped += batch.skipped
        }
        progress(apps.count, nil)
        let gone = Set(moved.filter { $0.value.error == nil }.keys)
        var results = apps.compactMap { moved[$0.path] }
        for item in items {
            if let reason = refusal(item, rules, gone: gone) {
                skipped.append(SkippedRemoval(path: item.path, reason: reason))
                continue
            }
            results.append(await move(item.path, item.bytes, item.identity))
        }
        return UninstallReport(results: results, skipped: skipped)
    }

    // No scan node stands behind these, so the ID is unused. Without contents, only Trash works.
    func collected(_ path: String, _ bytes: UInt64, _ identity: FileIdentity) -> CollectedItem {
        CollectedItem(id: 0, path: path, bytes: bytes, identity: identity, assessment: nil)
    }

    private func move(_ path: String, _ bytes: UInt64, _ identity: FileIdentity) async -> RemovalResult {
        await cleaner.remove([collected(path, bytes, identity)], method: .trash)[0]
    }

    func refusal(_ app: InstalledApp, _ rules: ProtectedPaths) -> String? {
        if Task.isCancelled { return "Cancelled." }
        if let reason = app.blockedReason { return reason }
        let inPlace = roots.applicationFolders.contains { isPath(app.path, within: $0) }
        if !inPlace || rules.covers(app.path) { return "This is protected." }
        return nil
    }

    private func refusal(_ item: RelatedItem, _ rules: ProtectedPaths, gone: Set<String>) -> String? {
        if Task.isCancelled { return "Cancelled." }
        if item.needsAdministrator || requiresAdministrator(item.path) { return "Needs an administrator." }
        if item.owners.isEmpty || !item.owners.allSatisfy(gone.contains) {
            return "An app it belongs to was not removed."
        }
        let parent = (item.path as NSString).deletingLastPathComponent
        let inPlace = roots.locations.contains { !$0.isSystem && $0.path == parent }
        if !inPlace || rules.covers(item.path) { return "This is protected." }
        return nil
    }
}
