import AppKit
import CoreServices

public struct RegisteredApp: Sendable, Equatable {
    public let identifier: String
    public let path: String

    public init(identifier: String, path: String) {
        self.identifier = identifier
        self.path = path
    }
}

/// What macOS knows about apps wherever they are. Tests replace it.
public protocol AppRegistry: Sendable {
    /// Apps registered for this identifier.
    func paths(for identifier: String) -> [String]
    /// Every app Spotlight has indexed. Nil if it cannot be asked.
    func indexedApps() -> [RegisteredApp]?
}

public struct SystemAppRegistry: AppRegistry {
    public init() {}

    public func paths(for identifier: String) -> [String] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).map(\.path)
    }

    public func indexedApps() -> [RegisteredApp]? {
        let wanted = "kMDItemContentType == 'com.apple.application-bundle'" as CFString
        guard let query = MDQueryCreate(nil, wanted, nil, nil),
              MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return nil }
        let apps = (0..<MDQueryGetResultCount(query)).compactMap { index -> RegisteredApp? in
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  let id = MDItemCopyAttribute(item, kMDItemCFBundleIdentifier) as? String else { return nil }
            return RegisteredApp(identifier: id, path: path)
        }
        // No apps at all means indexing is off.
        return apps.isEmpty ? nil : apps
    }
}
