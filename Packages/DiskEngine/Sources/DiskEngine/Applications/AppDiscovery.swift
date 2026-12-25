import Foundation

public struct AppDiscovery: Sendable {
    private let roots: AppRoots
    private let metadata: AppMetadata

    private static let ownIdentifier = "com.aa1labs.disklyzer"
    private static let protectedIdentifiers: Set<String> = ["com.apple.safari"]

    public init(roots: AppRoots = .standard, metadata: AppMetadata = .system) {
        self.roots = roots
        self.metadata = metadata
    }

    /// Apps in the application folders and their subfolders, sorted by name.
    /// Without sizes the names come quickly; `size(of:)` fills them in.
    public func installedApps(measureSizes: Bool = true) async throws -> InstalledAppScan {
        var bundles: [String] = []
        var unreadable: [String] = []
        for root in roots.applicationFolders {
            try find(in: root, depth: 0, bundles: &bundles, unreadable: &unreadable)
        }
        return try read(bundles, unreadable: unreadable, measureSizes: measureSizes)
    }

    /// Apps on other volumes: in their Applications folder, and near the top.
    func apps(onVolumes volumes: [String]) throws -> InstalledAppScan {
        var bundles: [String] = []
        var unreadable: [String] = []
        for volume in volumes {
            try find(in: volume + "/Applications", depth: 0, bundles: &bundles, unreadable: &unreadable)
            // The volume itself and one level of folders in it.
            try find(in: volume, depth: 3, bundles: &bundles, unreadable: &unreadable)
        }
        return try read(Array(Set(bundles)).sorted(), unreadable: unreadable, measureSizes: false)
    }

    private func read(_ bundles: [String], unreadable: [String],
                      measureSizes: Bool) throws -> InstalledAppScan {
        var unreadable = unreadable
        let sizer = measureSizes ? ItemSizer() : nil
        var apps: [InstalledApp] = []
        for bundle in bundles {
            try Task.checkCancellation()
            if let app = try read(bundle, sizer: sizer, unreadable: &unreadable) { apps.append(app) }
        }
        apps.sort { ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path) }
        return InstalledAppScan(apps: apps, unreadable: unreadable)
    }

    /// Where the apps are, without opening any of them. Ready long before their details.
    public func bundlePaths() async throws -> [String] {
        var bundles: [String] = []
        var unreadable: [String] = []
        for root in roots.applicationFolders {
            try find(in: root, depth: 0, bundles: &bundles, unreadable: &unreadable)
        }
        return bundles.sorted {
            ($0 as NSString).lastPathComponent.lowercased() < ($1 as NSString).lastPathComponent.lowercased()
        }
    }

    public func size(of path: String) async throws -> UInt64 { try ItemSizer().size(of: path).bytes }

    private func find(in folder: String, depth: Int, bundles: inout [String],
                      unreadable: inout [String]) throws {
        try Task.checkCancellation()
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder)
        } catch {
            if FileManager.default.fileExists(atPath: folder) { unreadable.append(folder) }
            return
        }
        for name in names where !name.hasPrefix(".") {
            let path = folder + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            if name.lowercased().hasSuffix(".app") {
                bundles.append(path)
            } else if depth < 4 {
                try find(in: path, depth: depth + 1, bundles: &bundles, unreadable: &unreadable)
            }
        }
    }

    /// Nil for the system's own protected apps.
    private func read(_ path: String, sizer: ItemSizer?, unreadable: inout [String]) throws -> InstalledApp? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        let reader = BundleReader(path: path)
        let plist = reader.info()
        let id = plist?["CFBundleIdentifier"] as? String
        if info.st_flags & UInt32(SF_RESTRICTED | SF_NOUNLINK) != 0
            || Self.protectedIdentifiers.contains(id?.lowercased() ?? "") { return nil }
        let size = try sizer?.size(of: path)
        if plist == nil || size?.denied == true { unreadable.append(path) }
        let embedded = try reader.embedded()
        let groups = Set(([path] + embedded.bundles).flatMap(metadata.entitledGroups))
        let admin = requiresAdministrator(path)
        return InstalledApp(
            name: String((path as NSString).lastPathComponent.dropLast(4)), bundleIdentifier: id,
            version: plist?["CFBundleShortVersionString"] as? String, path: path, bytes: size?.bytes,
            lastUsed: metadata.lastUsed(path), groupIdentifiers: groups.sorted(),
            embeddedIdentifiers: embedded.identifiers, needsAdministrator: admin,
            blockedReason: blocked(id: id), identity: identity(of: info))
    }

    private func blocked(id: String?) -> String? {
        guard let id = id?.lowercased() else { return nil }
        // The debug build counts as this app too.
        return id == Self.ownIdentifier || id == Self.ownIdentifier + ".debug"
            ? "DiskLyzer cannot uninstall itself." : nil
    }
}
