import Foundation

/// The identifiers that mean something is still installed, all lowercased.
struct InstalledEvidence: Sendable {
    enum Judgement: Equatable { case owned, shared(String), free }

    /// Apps, their parts and groups.
    private var owned: Set<String> = []
    private var vendors: Set<String> = []
    private var teams: Set<String> = []
    private(set) var notes: [String] = []

    /// Reads everything again.
    static func gather(_ sources: LeftoverSources) async throws -> InstalledEvidence {
        var found = InstalledEvidence()
        let discovery = AppDiscovery(roots: sources.roots, metadata: sources.metadata)
        let here = try await discovery.installedApps(measureSizes: false)
        let elsewhere = try discovery.apps(onVolumes: sources.volumes())
        for app in here.apps + elsewhere.apps { found.add(app) }
        let unreadable = here.unreadable.count + elsewhere.unreadable.count
        if unreadable > 0 {
            found.notes.append("Places with apps that could not be read: \(unreadable). "
                               + "An app may have been missed.")
        }
        found.addIndexed(sources.registry)
        found.addPlugins(sources.pluginFolders)
        found.addLaunchItems(sources.roots)
        return found
    }

    private mutating func add(_ app: InstalledApp) {
        if let id = app.bundleIdentifier { addInstalled(id) }
        app.embeddedIdentifiers.forEach { own($0) }
        for group in app.groupIdentifiers {
            own(group)
            if let first = group.split(separator: ".").first.map(String.init), LeftoverName.isTeam(first) {
                teams.insert(first)
            }
        }
    }

    private mutating func addInstalled(_ id: String) {
        own(id)
        let parts = id.lowercased().split(separator: ".")
        if parts.count >= 2 { vendors.insert(parts.prefix(2).joined(separator: ".")) }
    }

    private mutating func own(_ id: String) {
        guard id.contains(".") else { return }
        owned.insert(id.lowercased())
        if case .identifier(let bare, _) = LeftoverName.parse(id) { owned.insert(bare.lowercased()) }
    }

    private mutating func addIndexed(_ registry: any AppRegistry) {
        guard let apps = registry.indexedApps() else {
            notes.append("Spotlight could not be searched, so an app in an unusual place may have been missed.")
            return
        }
        for app in apps where LeftoverSources.isInstalled(at: app.path) { addInstalled(app.identifier) }
    }

    private mutating func addPlugins(_ folders: [String]) {
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let info = readPlist("\(folder)/\(name)/Contents/Info.plist")
                if let id = info?["CFBundleIdentifier"] as? String { addInstalled(id) }
            }
        }
    }

    /// A background item whose program is still there belongs to installed software.
    private mutating func addLaunchItems(_ roots: AppRoots) {
        let folders = [roots.userLibrary + "/LaunchAgents", roots.systemLibrary + "/LaunchAgents",
                       roots.systemLibrary + "/LaunchDaemons"]
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                guard let plist = readPlist(folder + "/" + name),
                      let program = plist["Program"] as? String
                        ?? (plist["ProgramArguments"] as? [String])?.first,
                      LeftoverSources.isInstalled(at: program) else { continue }
                own((name as NSString).deletingPathExtension)
                if let label = plist["Label"] as? String { own(label) }
            }
        }
    }

    /// Asks what is registered and running now about this identifier and what it extends.
    func judge(_ identifier: String, team: String?, sources: LeftoverSources) -> Judgement {
        let id = identifier.lowercased()
        let running = sources.running().compactMap { $0.bundleIdentifier?.lowercased() }
        if owned.contains(where: { Self.related(id, $0) }) || running.contains(where: { Self.related(id, $0) }) {
            return .owned
        }
        var parts = identifier.split(separator: ".")
        while parts.count >= 3 {
            let asked = parts.joined(separator: ".")
            if sources.registry.paths(for: asked).contains(where: LeftoverSources.isInstalled) { return .owned }
            parts.removeLast()
        }
        if vendors.contains(id.split(separator: ".").prefix(2).joined(separator: ".")) {
            return .shared("Another app from the same maker is installed.")
        }
        if let team, teams.contains(team) {
            return .shared("An installed app shares folders under the same developer team.")
        }
        return .free
    }

    /// The same, a part of it, or what it is part of.
    private static func related(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix(b + ".") || b.hasPrefix(a + ".")
    }
}
