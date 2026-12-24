import Foundation

/// Folders that are never offered for removal. Compared without case, which over-protects on
/// case-sensitive volumes.
struct ProtectedPaths: Sendable {
    struct Entry: Sendable {
        var children: [String: Int] = [:]
        var isExact = false
        var isSubtree = false
    }

    /// A tree of path components. Entry 0 is `/`.
    private(set) var entries: [Entry] = [Entry()]

    init(subtrees: [String], exact: [String]) {
        for path in subtrees { let i = insert(path); entries[i].isSubtree = true }
        for path in exact { let i = insert(path); entries[i].isExact = true }
    }

    private static let systemFolders = ["System", "Library", "usr", "bin", "sbin", "private", "dev", "cores"]

    /// The rules for this Mac and the volumes mounted right now.
    static var system: ProtectedPaths { standard(volumes: mountedVolumes()) }

    /// The rules for one scan. A scan never crosses a mount, so only the volumes that hold its
    /// root are looked at. Other drives and network shares are left alone.
    static func system(scanning root: String) -> ProtectedPaths {
        standard(volumes: mountedVolumes().filter { isPath(root, within: $0) })
    }

    private static func mountedVolumes() -> [String] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []).map(\.path)
    }

    static func standard(volumes: [String]) -> ProtectedPaths {
        let other = volumeLists(volumes)
        return ProtectedPaths(
            subtrees: systemFolders.map { "/" + $0 } + other.subtrees,
            exact: ["/", "/Users", "/Applications", "/opt", "/Volumes"] + volumes
                + homeFolders(NSHomeDirectory()) + homes(in: "/Users") + other.exact)
    }

    /// Only what other volumes add: the same system and home rules below each volume root.
    static func volumeRules(_ volumes: [String]) -> ProtectedPaths {
        let lists = volumeLists(volumes)
        return ProtectedPaths(subtrees: lists.subtrees, exact: lists.exact)
    }

    private static func volumeLists(_ volumes: [String]) -> (subtrees: [String], exact: [String]) {
        var subtrees: [String] = []
        var exact: [String] = []
        for volume in volumes where volume != "/" {
            exact += [volume] + ["/Users", "/Applications", "/opt", "/Volumes"].map { volume + $0 }
            exact += homes(in: volume + "/Users")
            // Elsewhere, folders with these names are ordinary folders.
            if FileManager.default.fileExists(atPath: volume + "/System/Library/CoreServices") {
                subtrees += systemFolders.map { volume + "/" + $0 }
            }
        }
        return (subtrees, exact)
    }

    private static func homes(in users: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: users)) ?? []
        return names.flatMap { homeFolders(users + "/" + $0) }
    }

    private static func homeFolders(_ home: String) -> [String] {
        let library = ["Application Support", "Containers", "Group Containers", "Keychains", "Mail",
                       "Messages", "Preferences", "Mobile Documents", "CloudStorage"]
        let inHome = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures",
                      "Public", ".ssh", ".gnupg"] + library.map { "Library/" + $0 }
        return [home] + inHome.map { home + "/" + $0 }
    }

    func child(of entry: Int, named name: String) -> Int? { entries[entry].children[name.lowercased()] }

    func covers(_ path: String) -> Bool {
        var at = 0
        for part in pathComponents(path) {
            if entries[at].isSubtree { return true }
            guard let next = child(of: at, named: part) else { return false }
            at = next
        }
        return entries[at].isSubtree || entries[at].isExact
    }

    private mutating func insert(_ path: String) -> Int {
        var at = 0
        for part in pathComponents(path) {
            let key = part.lowercased()
            if let next = entries[at].children[key] {
                at = next
            } else {
                entries.append(Entry())
                entries[at].children[key] = entries.count - 1
                at = entries.count - 1
            }
        }
        return at
    }
}
