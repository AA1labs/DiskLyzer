import Foundation

/// Only the search makes these, so nothing else can be handed to `QuickClean.delete`.
public struct QuickCleanItem: Identifiable, Sendable {
    /// Its ID is unique among quick clean items only.
    public let item: CollectedItem
    public let category: Category
    /// Set if the app using this folder is running.
    public let runningApp: String?
    /// The bundle identifiers, and names, that would mean the folder is in use.
    public let owners: [String]
    /// Which of the fixed places it is, relative to the home folder. Nil for an app cache.
    public var location: String? = nil
    public var fileCount = 0
    public var modified: Date? = nil
    /// The installed app an app cache belongs to, where one is known.
    public var appName: String? = nil
    public var appPath: String? = nil
    public var id: NodeID { item.id }
    /// Listed on its own, to be checked first.
    public var isAppCache: Bool { category == .caches }
    public var folderName: String { (item.path as NSString).lastPathComponent }

    /// The running app that means this folder is in use now, if any.
    public func openApp(among running: Set<String>) -> String? {
        QuickCleanLocation.inUse(owners: owners, running: running)
    }
    public var bytes: UInt64 { item.bytes }
}

/// Why a location that exists is not offered.
public enum QuickCleanSkip: Sendable, Equatable {
    case link, cloudOnly, otherVolume, protected, incomplete
}

/// How far a search is. `current` is the place being looked at, and nil when it has ended.
public struct QuickCleanProgress: Sendable, Equatable {
    public let done, total: Int
    public let current: String?
}

public enum QuickCleanEvent: Sendable {
    case progress(QuickCleanProgress)
    case found(QuickCleanItem)
    case skipped(path: String, QuickCleanSkip)
    /// App caches that are not listed: no app could be named for them, or they are small.
    case appCachesLeftOut(unidentified: Int, small: Int)
    /// Not part of what quick clean removes. Nil if it cannot be read.
    case trash(bytes: UInt64?)
}

public struct QuickCleanRemoval: Sendable {
    public let results: [RemovalResult]
    /// How much the free space of the volume grew. Nil if it cannot be read.
    public let freedBytes: UInt64?
}
