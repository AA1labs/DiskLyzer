import Foundation

/// Where applications and their files are looked for. Tests point these at temporary folders.
public struct AppRoots: Sendable {
    public let applicationFolders: [String]
    public let userLibrary: String
    public let systemLibrary: String

    public init(applicationFolders: [String], userLibrary: String, systemLibrary: String) {
        self.applicationFolders = applicationFolders
        self.userLibrary = userLibrary
        self.systemLibrary = systemLibrary
    }

    public static var standard: AppRoots {
        let home = NSHomeDirectory()
        return AppRoots(applicationFolders: ["/Applications", home + "/Applications"],
                        userLibrary: home + "/Library", systemLibrary: "/Library")
    }

    var locations: [Location] {
        let user: [(String, RelatedKind)] = [
            ("Application Support", .applicationSupport), ("Caches", .caches),
            ("Preferences", .preferences), ("Preferences/ByHost", .preferences),
            ("Containers", .container), ("Group Containers", .groupContainer), ("Logs", .logs),
            ("Saved Application State", .savedState), ("HTTPStorages", .httpStorage),
            ("WebKit", .webKit), ("Cookies", .cookies), ("LaunchAgents", .launchAgent),
            ("Application Scripts", .applicationScripts),
        ]
        let system: [(String, RelatedKind)] = [
            ("Application Support", .applicationSupport), ("Caches", .caches),
            ("Preferences", .preferences), ("LaunchAgents", .launchAgent),
            ("LaunchDaemons", .launchDaemon), ("PrivilegedHelperTools", .privilegedHelper), ("Logs", .logs),
        ]
        return user.map { Location(path: userLibrary + "/" + $0.0, kind: $0.1, isSystem: false) }
            + system.map { Location(path: systemLibrary + "/" + $0.0, kind: $0.1, isSystem: true) }
    }
}

struct Location: Sendable {
    let path: String
    let kind: RelatedKind
    let isSystem: Bool
}

/// Whether moving this to the Trash would take more rights than this user has.
func requiresAdministrator(_ path: String) -> Bool {
    var info = stat()
    guard lstat(path, &info) == 0 else { return false }
    let parent = (path as NSString).deletingLastPathComponent
    if access(parent, W_OK) != 0 { return true }
    var above = stat()
    if lstat(parent, &above) == 0, above.st_mode & S_ISVTX != 0, info.st_uid != getuid() { return true }
    // A folder has to be writable itself to move into another folder.
    return info.st_mode & S_IFMT == S_IFDIR && info.st_uid != getuid() && access(path, W_OK) != 0
}

func identity(of info: stat) -> FileIdentity { FileIdentity(device: info.st_dev, inode: info.st_ino) }
