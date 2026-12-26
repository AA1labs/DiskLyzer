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

/// Moves apps and their ticked files to the Trash through `Cleaner`. An app that needs an
/// administrator goes through the system recycler instead, and macOS asks for the password.
public struct Uninstaller: Sendable {
    private let cleaner: Cleaner
    private let roots: AppRoots
    private let protected: ProtectedPaths?
    private let recycler: SystemRecycler

    public init(cleaner: Cleaner = Cleaner(), roots: AppRoots = .standard,
                recycler: @escaping SystemRecycler = workspaceRecycler) {
        self.cleaner = cleaner
        self.roots = roots
        self.recycler = recycler
        protected = nil
    }

    init(cleaner: Cleaner, roots: AppRoots, protected: ProtectedPaths,
         recycler: @escaping SystemRecycler = workspaceRecycler) {
        self.cleaner = cleaner
        self.roots = roots
        self.protected = protected
        self.recycler = recycler
    }

    /// Bundles go first. An item stays unless every app that owns it has gone. `progress` hears how
    /// many apps are over, before each app and before the items.
    public func remove(apps: [InstalledApp], items: [RelatedItem],
                       progress: @Sendable (Int) -> Void = { _ in }) async -> UninstallReport {
        let rules = protected ?? .system
        var results: [RemovalResult] = []
        var skipped: [SkippedRemoval] = []
        var gone: Set<String> = []
        for (index, app) in apps.enumerated() {
            progress(index)
            if let reason = refusal(app, rules) {
                skipped.append(SkippedRemoval(path: app.path, reason: reason))
                continue
            }
            let result = await moveBundle(app)
            results.append(result)
            if result.error == nil { gone.insert(app.path) }
        }
        progress(apps.count)
        for item in items {
            if let reason = refusal(item, rules, gone: gone) {
                skipped.append(SkippedRemoval(path: item.path, reason: reason))
                continue
            }
            results.append(await move(item.path, item.bytes, item.identity))
        }
        return UninstallReport(results: results, skipped: skipped)
    }

    /// Puts back everything that went to the Trash. Returns what could not be.
    public func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        var failed: [SkippedRemoval] = []
        for result in report.results.reversed() where result.error == nil {
            let path = result.item.path
            guard let trashed = result.trashed else {
                failed.append(SkippedRemoval(path: path, reason: "Its place in the Trash is unknown."))
                continue
            }
            do {
                try await cleaner.restore(result.item, from: trashed)
            } catch {
                failed.append(SkippedRemoval(path: path, reason: error.localizedDescription))
            }
        }
        return failed
    }

    private func moveBundle(_ app: InstalledApp) async -> RemovalResult {
        guard requiresAdministrator(app.path) else {
            return await move(app.path, app.bytes ?? 0, app.identity)
        }
        let item = collected(app.path, app.bytes ?? 0, app.identity)
        do {
            try cleaner.check(app.path, is: app.identity)
            let trashed = try await recycler(URL(fileURLWithPath: app.path))
            var info = stat()
            // A declined prompt can come back without an error.
            if lstat(app.path, &info) == 0 { return failed(item, "It was not moved.") }
            return RemovalResult(item: item, error: nil, isPartial: false, trashed: trashed)
        } catch let failure as RemovalFailure {
            return failed(item, failure.message)
        } catch {
            return failed(item, "It was not moved. \(error.localizedDescription)")
        }
    }

    private func failed(_ item: CollectedItem, _ reason: String) -> RemovalResult {
        RemovalResult(item: item, error: reason, isPartial: false)
    }

    // No scan node stands behind these, so the ID is unused. Without contents, only Trash works.
    private func collected(_ path: String, _ bytes: UInt64, _ identity: FileIdentity) -> CollectedItem {
        CollectedItem(id: 0, path: path, bytes: bytes, identity: identity, assessment: nil)
    }

    private func move(_ path: String, _ bytes: UInt64, _ identity: FileIdentity) async -> RemovalResult {
        await cleaner.remove([collected(path, bytes, identity)], method: .trash)[0]
    }

    private func refusal(_ app: InstalledApp, _ rules: ProtectedPaths) -> String? {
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
