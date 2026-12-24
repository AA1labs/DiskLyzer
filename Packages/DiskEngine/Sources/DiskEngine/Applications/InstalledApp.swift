import Foundation

public struct InstalledApp: Sendable, Identifiable, Hashable {
    public let name: String
    public let bundleIdentifier: String?
    public let version: String?
    public let path: String
    /// Allocated size of the bundle. Nil until measured.
    public let bytes: UInt64?
    /// From Spotlight. Nil if unknown.
    public let lastUsed: Date?
    public let groupIdentifiers: [String]
    /// Extensions and helpers inside the bundle.
    public let embeddedIdentifiers: [String]
    public let needsAdministrator: Bool
    /// Why it cannot be removed here. Nil if it can.
    public let blockedReason: String?
    public let identity: FileIdentity

    public var id: String { path }
    public var isRemovable: Bool { blockedReason == nil }
}

public struct InstalledAppScan: Sendable {
    public let apps: [InstalledApp]
    /// Folders and bundles that could not be read.
    public let unreadable: [String]
}

public enum RelatedKind: String, Sendable, CaseIterable {
    case applicationSupport, caches, preferences, container, groupContainer, logs, savedState
    case httpStorage, webKit, cookies, launchAgent, launchDaemon, privilegedHelper, applicationScripts
}

public enum MatchConfidence: Sendable { case certain, possible }

public struct RelatedItem: Sendable, Identifiable, Hashable {
    public let path: String
    public let bytes: UInt64
    public let kind: RelatedKind
    public let confidence: MatchConfidence
    public let reason: String
    public let needsAdministrator: Bool
    /// Paths of the selected apps it belongs to. All of them must be removed for it to go.
    public let owners: [String]
    public let identity: FileIdentity

    public var id: String { path }
    public var isPreselected: Bool { confidence == .certain && !needsAdministrator }
}

public struct RelatedScan: Sendable {
    public let items: [RelatedItem]
    public let unreadable: [String]
}
