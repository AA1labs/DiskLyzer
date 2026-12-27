import Foundation

/// The folders directly in `Library/Caches`. They are only ever check first, and macOS's are locked.
extension QuickClean {
    /// The folders that will be looked at. Says why if the place itself cannot be listed.
    func appCacheCandidates(to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [CacheCandidate] {
        let relative = "Library/Caches"
        return folders(in: relative, to: continuation)
            .filter { !Self.isNeverListed($0) && isReal(relative + "/" + $0) }
            .map { name in
                let (owner, lock) = cacheOwner(of: name)
                return CacheCandidate(relative: relative + "/" + name, kind: .appCache, lock: lock, owner: owner)
            }
    }

    /// This app's caches, hidden ones and those already listed as safe.
    static func isNeverListed(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix(".") || lower.contains("disklyzer") || safeCaches.contains(lower)
    }

    private static let safeCaches: Set<String> = Set(QuickCleanLocation.all.compactMap { location in
        let parts = location.path.split(separator: "/")
        guard parts.count == 3, location.path.hasPrefix("Library/Caches/") else { return nil }
        return parts[2].lowercased()
    })

    private static let systemCaches: Set<String> = [
        "animoji", "askpermissiond", "cloudkit", "familycircle", "gamekit", "geoservices", "knowledge",
        "metadata", "passkit", "siritts", "storeassetd", "storedownloadd", "trustd",
    ]

    /// Ordinary Apple apps, whose caches can be ticked.
    private static let ordinaryApple: [String: String] = [
        "com.apple.safari": "Safari", "com.apple.music": "Music", "com.apple.podcasts": "Podcasts",
        "com.apple.tv": "TV", "com.apple.ibooksx": "Books", "com.apple.maps": "Maps", "com.apple.news": "News",
    ]

    static func isApple(_ identifier: String) -> Bool { identifier.lowercased().contains("com.apple.") }

    private func cacheOwner(of folder: String) -> (CacheOwner, QuickCleanLock?) {
        let lower = folder.lowercased()
        var owner = CacheOwner(names: [folder], group: lower, groupName: folder)
        if let name = Self.ordinaryApple[lower] {
            (owner.ids, owner.names, owner.appName) = ([folder], [name], name)
            (owner.groupName, owner.isIdentified) = (name, true)
            return (owner, nil)
        }
        if Self.isApple(folder) || Self.systemCaches.contains(lower) { return (owner, .system) }
        if let (app, ids) = installedApp(matching: folder) {
            (owner.ids, owner.names) = ([folder] + ids, [folder, app.name])
            (owner.appName, owner.appPath, owner.isIdentified) = (app.name, app.path, true)
            (owner.group, owner.groupName) = (app.path, app.name)
            // Apple's own apps are part of macOS.
            return (owner, ids.contains(where: Self.isApple) ? .system : nil)
        }
        if Self.isBundleID(folder) { (owner.ids, owner.isIdentified) = ([folder], true) }
        return (owner, nil)
    }
}
