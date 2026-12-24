import Foundation

/// What the library folders held when they were read. Sizes are measured once, when first asked.
public actor RelatedIndex {
    struct Claim: Sendable {
        let app: InstalledApp
        let claim: OwnershipClaim
    }

    struct Entry: Sendable {
        let path: String
        let location: Location
        let claims: [Claim]
    }

    private struct Match {
        let confidence: MatchConfidence
        let reason: String
        let owners: [String]
    }

    private let entries: [Entry]
    private let unreadable: [String]
    private let protected: ProtectedPaths
    private let measure: @Sendable (String) -> Bool
    private let sizer = ItemSizer()
    private var sizes: [String: ItemSizer.Size] = [:]

    init(entries: [Entry], unreadable: [String], protected: ProtectedPaths,
         measure: @escaping @Sendable (String) -> Bool) {
        self.entries = entries
        self.unreadable = unreadable
        self.protected = protected
        self.measure = measure
    }

    public func items(for selected: [InstalledApp]) throws -> RelatedScan {
        // DiskLyzer itself is never taken apart.
        let removable = Set(selected.filter(\.isRemovable).map(\.path))
        var items: [RelatedItem] = []
        var denied = unreadable
        for entry in entries {
            try Task.checkCancellation()
            guard let match = judge(entry.claims, removable),
                  let item = try item(entry, match, unreadable: &denied) else { continue }
            items.append(item)
        }
        return RelatedScan(items: items, unreadable: denied)
    }

    private func judge(_ claims: [Claim], _ removable: Set<String>) -> Match? {
        let mine = claims.filter { removable.contains($0.app.path) }
        guard let first = mine.first else { return nil }
        let owners = mine.map(\.app.path)
        if let other = claims.first(where: { !removable.contains($0.app.path) }) {
            return Match(confidence: .possible, reason: "Also used by \(other.app.name).", owners: owners)
        }
        if let strong = mine.first(where: { $0.claim.strength == .exact }) {
            return Match(confidence: .certain, reason: strong.claim.reason, owners: owners)
        }
        return Match(confidence: .possible, reason: first.claim.reason, owners: owners)
    }

    private func item(_ entry: Entry, _ match: Match,
                      unreadable: inout [String]) throws -> RelatedItem? {
        let path = entry.path
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno != ENOENT { unreadable.append(path) }
            return nil
        }
        // Links are never offered. The system library is listed but never removed from here.
        let isSystem = entry.location.isSystem
        guard info.st_mode & S_IFMT != S_IFLNK, isSystem || !protected.covers(path) else { return nil }
        let size = try size(of: path)
        if size.denied { unreadable.append(path) }
        return RelatedItem(
            path: path, bytes: size.bytes, kind: entry.location.kind, confidence: match.confidence,
            reason: match.reason, needsAdministrator: isSystem || requiresAdministrator(path),
            owners: match.owners, identity: identity(of: info))
    }

    private func size(of path: String) throws -> ItemSizer.Size {
        if let known = sizes[path] { return known }
        let size = measure(path) ? try sizer.size(of: path) : ItemSizer.Size()
        sizes[path] = size
        return size
    }
}
