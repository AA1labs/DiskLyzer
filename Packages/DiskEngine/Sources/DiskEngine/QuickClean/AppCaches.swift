import Foundation

/// The folders directly in `Library/Caches` whose app can be named. They are only ever check first.
extension QuickClean {
    /// Smaller ones are not worth a row.
    static let smallestAppCache: UInt64 = 10_000_000
    /// After the fixed locations, so that item IDs stay unique.
    private static let firstAppCacheID = 1000

    private struct Owner {
        let ids: [String]
        var app: InstalledApp?
    }

    /// The folders that will be looked at. Says why if the place itself cannot be listed.
    func appCacheNames(to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [String] {
        let relative = "Library/Caches"
        let caches = home + "/" + relative
        switch reach(relative) {
        case .absent: return []
        case .refused(let why):
            continuation.yield(.skipped(path: caches, why))
            return []
        case .folder: break
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: caches) else {
            continuation.yield(.skipped(path: caches, .incomplete))
            return []
        }
        return names.sorted().filter { !Self.isNeverListed($0) && isReal($0) }
    }

    func reportAppCaches(_ names: [String], to continuation: AsyncStream<QuickCleanEvent>.Continuation,
                         lookingAt: (String) -> Void) async {
        var unidentified = 0, small = 0
        for (index, name) in names.enumerated() where !Task.isCancelled {
            lookingAt("Library/Caches/" + name)
            guard let owner = owner(of: name) else {
                unidentified += 1
                continue
            }
            // Apple's own apps are part of macOS.
            if owner.ids.contains(where: { $0.lowercased().hasPrefix("com.apple.") }) { continue }
            let path = home + "/Library/Caches/" + name
            guard let event = await look(atCache: path, id: NodeID(Self.firstAppCacheID + index), owner: owner)
            else {
                small += 1
                continue
            }
            if !Task.isCancelled { continuation.yield(event) }
        }
        if !Task.isCancelled {
            continuation.yield(.appCachesLeftOut(unidentified: unidentified, small: small))
        }
    }

    /// A folder, or something that must be reported as skipped. Files and vanished entries are not.
    private func isReal(_ name: String) -> Bool {
        if case .absent = reach("Library/Caches/" + name) { return false }
        return true
    }

    /// Nil if it is too small to list.
    private func look(atCache path: String, id: NodeID, owner: Owner) async -> QuickCleanEvent? {
        if case .refused(let why) = reach("Library/Caches/" + (path as NSString).lastPathComponent) {
            return .skipped(path: path, why)
        }
        switch await size(path, id: id, category: .caches) {
        case .skipped(let why): return .skipped(path: path, why)
        case .empty: return nil
        case .item(let item, let files, let modified):
            guard item.bytes >= Self.smallestAppCache else { return nil }
            var found = QuickCleanItem(
                item: item, category: .caches,
                runningApp: QuickCleanLocation.inUse(owners: owner.ids, running: running), owners: owner.ids)
            (found.fileCount, found.modified) = (files, modified)
            found.appName = owner.app?.name
            found.appPath = owner.app?.path
            return .found(found)
        }
    }

    /// Caches of macOS, of this app, and those already listed as safe.
    static func isNeverListed(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix(".") || lower.contains("com.apple.") || lower.contains("disklyzer") { return true }
        return systemCaches.contains(lower) || safeCaches.contains(lower)
    }

    private static let safeCaches: Set<String> = Set(QuickCleanLocation.all.compactMap { location in
        let parts = location.path.split(separator: "/")
        guard parts.count == 3, location.path.hasPrefix("Library/Caches/") else { return nil }
        return parts[2].lowercased()
    })

    private static let systemCaches: Set<String> = [
        "animoji", "askpermissiond", "cloudkit", "familycircle", "gamekit", "geoservices", "knowledge",
        "metadata", "passkit", "storeassetd", "storedownloadd", "trustd",
    ]

    /// Nil unless an installed app matches, or the name is a bundle identifier.
    private func owner(of folder: String) -> Owner? {
        let lower = folder.lowercased()
        // The longest match, as one app's identifier can begin with another's.
        let byID = apps.filter { app in
            guard let id = app.bundleIdentifier?.lowercased(), !id.isEmpty else { return false }
            return lower == id || lower.hasPrefix(id + ".")
        }.max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
        if let byID, let id = byID.bundleIdentifier { return Owner(ids: [folder, id], app: byID) }
        let named = apps.filter { $0.name.lowercased() == lower }
        let ids = named.compactMap(\.bundleIdentifier)
        // An app without an identifier cannot be seen running.
        if !named.isEmpty { return ids.count == named.count ? Owner(ids: ids, app: named.first) : nil }
        return Self.isBundleID(folder) ? Owner(ids: [folder]) : nil
    }

    static func isBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, (2...6).contains(parts[0].count), parts[0].allSatisfy(\.isLetter)
        else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
    }
}
