import Foundation

/// The caches inside the profile folders of Chromium and Electron apps.
extension QuickClean {
    private static let support = "Library/Application Support"
    private static let deepestProfile = 4
    private static let mostFolders = 4000

    /// Only these, and only in a folder proved to be a profile.
    private static let webCaches = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "ShaderCache",
        "GrShaderCache", "CachedData", "Service Worker/CacheStorage", "Service Worker/ScriptCache",
    ]

    /// Not walked into: the caches themselves, stored data and the system's own.
    private static let closed: Set<String> = Set(webCaches.map { $0.lowercased() } + [
        "service worker", "indexeddb", "local storage", "session storage", "databases", "file system",
        "webstorage", "mobilesync", "clouddocs", "fileprovider", "addressbook", "callhistorydb",
    ])

    private static func isClosed(_ name: String) -> Bool {
        let lower = name.lowercased()
        return closed.contains(lower) || isApple(lower) || lower.contains("disklyzer")
    }

    func webCacheCandidates(to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [CacheCandidate] {
        var found: [CacheCandidate] = []
        var queue = folders(in: Self.support, to: continuation).filter { !Self.isClosed($0) }.map { [$0] }
        var at = 0
        var visited = 0
        // Level by level, so that the limit cuts the deepest ones.
        while at < queue.count && visited < Self.mostFolders && !Task.isCancelled {
            let parts = queue[at]
            at += 1
            let relative = Self.support + "/" + parts.joined(separator: "/")
            guard case .folder = reach(relative) else { continue }
            visited += 1
            if isProfile(relative) { found += webCaches(in: relative, parts: parts, to: continuation) }
            guard parts.count < Self.deepestProfile,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative)
            else { continue }
            queue += names.sorted().filter { !Self.isClosed($0) }.map { parts + [$0] }
        }
        return found
    }

    /// Stored data or settings of a browser, beside a cache that only a browser engine makes.
    private func isProfile(_ relative: String) -> Bool {
        func isFolder(_ name: String) -> Bool {
            if case .folder = reach(relative + "/" + name) { return true }
            return false
        }
        var info = stat()
        let preferences = lstat(home + "/" + relative + "/Preferences", &info) == 0
            && info.st_mode & S_IFMT == S_IFREG
        return (preferences || isFolder("Local Storage")) && (isFolder("GPUCache") || isFolder("Code Cache"))
    }

    private func webCaches(in relative: String, parts: [String],
                           to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [CacheCandidate] {
        let (owner, lock) = webOwner(parts)
        return Self.webCaches.compactMap { name in
            let cache = relative + "/" + name
            switch reach(cache) {
            case .absent: return nil
            case .refused(let why):
                continuation.yield(.skipped(path: home + "/" + cache, why))
                return nil
            case .folder:
                return CacheCandidate(relative: cache, kind: .webCache, lock: lock, owner: owner)
            }
        }
    }

    /// From the top folder, or else the second one below a vendor's.
    private func webOwner(_ parts: [String]) -> (CacheOwner, QuickCleanLock?) {
        let top = parts[0]
        let second = parts.count > 1 ? parts[1] : nil
        var owner = CacheOwner(names: [top], group: "name:" + top.lowercased(), groupName: top)
        if let second { owner.names += [second, "\(top) \(second)"] }
        var tries = [(alias: top, names: [top])]
        if let second { tries.append((alias: "\(top)/\(second)", names: [second, "\(top) \(second)"])) }
        for one in tries {
            if let id = Self.alias(one.alias) {
                owner.ids = [id]
                owner.group = id.lowercased()
                if let app = installedApp(withID: id) {
                    name(&owner, after: app)
                } else {
                    owner.groupName = one.names[0]
                }
                return (owner, nil)
            }
            for folder in one.names {
                guard let (app, ids) = installedApp(matching: folder) else { continue }
                owner.ids = ids
                name(&owner, after: app)
                return (owner, ids.contains(where: Self.isApple) ? .system : nil)
            }
        }
        if Self.isBundleID(top) { (owner.ids, owner.isIdentified) = ([top], true) }
        return (owner, nil)
    }

    private func name(_ owner: inout CacheOwner, after app: InstalledApp) {
        owner.names.append(app.name)
        (owner.appName, owner.appPath, owner.isIdentified) = (app.name, app.path, true)
        (owner.group, owner.groupName) = (app.path, app.name)
    }
}
