import Foundation

/// Moves found items to the Trash through `Cleaner`, with the uninstaller's report and undo.
struct FoundRemover: Sendable {
    let cleaner: Cleaner
    let protected: ProtectedPaths?

    /// `refusal` says why an item has to stay, and is asked immediately before its move.
    func remove(_ items: [FoundItem], refusal: @Sendable (FoundItem) -> String?) async -> UninstallReport {
        let rules = protected ?? .system
        var results: [RemovalResult] = []
        var skipped: [SkippedRemoval] = []
        for item in items {
            if let reason = refusal(item) ?? check(item, rules) {
                skipped.append(SkippedRemoval(path: item.path, reason: reason))
                continue
            }
            let collected = CollectedItem(id: 0, path: item.path, bytes: item.bytes, identity: item.identity,
                                          assessment: nil)
            results += await cleaner.remove([collected], method: .trash)
        }
        return UninstallReport(results: results, skipped: skipped)
    }

    func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        // These were moved by this user, never by Finder.
        await Uninstaller(cleaner: cleaner, mover: nil).restore(report)
    }

    private func check(_ item: FoundItem, _ rules: ProtectedPaths) -> String? {
        if Task.isCancelled { return "Cancelled." }
        if rules.covers(item.path) { return "This is protected." }
        do {
            let now = try ItemSizer().size(of: item.path)
            if now.bytes != item.bytes || now.files != item.files || now.modified != item.modified {
                return "It changed since it was found. Check again."
            }
        } catch {
            return "It could not be checked again."
        }
        return nil
    }
}
