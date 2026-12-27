import Foundation

/// Which app a folder belongs to, as far as that can be told.
struct CacheOwner: Sendable {
    /// Bundle identifiers that mean it is in use.
    var ids: [String] = []
    /// Names of running apps that mean the same.
    var names: [String] = []
    var appName: String?
    var appPath: String?
    var group: String
    var groupName: String
    var isIdentified = false
}

extension QuickClean {
    /// Folders in Application Support whose names are not those of their apps.
    private static let aliases: [String: String] = [
        "code": "com.microsoft.VSCode", "code - insiders": "com.microsoft.VSCodeInsiders",
        "cursor": "com.todesktop.230313mzl4w4u92", "google/chrome": "com.google.Chrome",
        "bravesoftware/brave-browser": "com.brave.Browser", "microsoft edge": "com.microsoft.edgemac",
        "arc": "company.thebrowser.Browser", "discord": "com.hnc.Discord", "slack": "com.tinyspeck.slackmacgap",
        "claude": "com.anthropic.claudefordesktop", "obsidian": "md.obsidian", "notion": "notion.id",
    ]

    static func alias(_ folder: String) -> String? { aliases[folder.lowercased()] }

    /// The installed app with this identifier, or one the folder name begins with, or else this name.
    /// Nil if the name is shared by apps of which one has no identifier.
    func installedApp(matching folder: String) -> (app: InstalledApp, ids: [String])? {
        let lower = folder.lowercased()
        // The longest match, as one app's identifier can begin with another's.
        let byID = apps.filter { app in
            guard let id = app.bundleIdentifier?.lowercased(), !id.isEmpty else { return false }
            return lower == id || lower.hasPrefix(id + ".")
        }.max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
        if let byID, let id = byID.bundleIdentifier { return (byID, [id]) }
        let named = apps.filter { $0.name.lowercased() == lower }
        let ids = named.compactMap(\.bundleIdentifier)
        // An app without an identifier cannot be seen running.
        guard let first = named.first, ids.count == named.count else { return nil }
        return (first, ids)
    }

    func installedApp(withID id: String) -> InstalledApp? {
        apps.first { $0.bundleIdentifier?.lowercased() == id.lowercased() }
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
