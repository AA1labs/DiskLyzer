import Foundation

/// Where to look for leftovers, and for signs that their app is still there.
public struct LeftoverSources: Sendable {
    let roots: AppRoots
    let registry: any AppRegistry
    let running: @Sendable () -> [RunningProcess]
    let volumes: @Sendable () -> [String]
    /// Folders of plug-ins, which have identifiers but are not apps.
    let pluginFolders: [String]
    let metadata: AppMetadata

    public init(roots: AppRoots, registry: any AppRegistry,
                running: @escaping @Sendable () -> [RunningProcess], volumes: @escaping @Sendable () -> [String],
                pluginFolders: [String], metadata: AppMetadata = .system) {
        self.roots = roots
        self.registry = registry
        self.running = running
        self.volumes = volumes
        self.pluginFolders = pluginFolders
        self.metadata = metadata
    }

    public static var system: LeftoverSources {
        let plugins = ["PreferencePanes", "Screen Savers", "QuickLook", "Services", "Internet Plug-Ins",
                       "Input Methods", "Spotlight", "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST",
                       "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/HAL"]
        let roots = AppRoots.standard
        return LeftoverSources(
            roots: roots, registry: SystemAppRegistry(), running: systemRunningProcesses, volumes: otherVolumes,
            pluginFolders: [roots.userLibrary, roots.systemLibrary].flatMap { library in
                plugins.map { library + "/" + $0 }
            })
    }

    @Sendable private static func otherVolumes() -> [String] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
        return urls.map(\.path).filter { $0 != "/" }
    }

    /// The bundle still exists and is not in a Trash.
    static func isInstalled(at path: String) -> Bool {
        !pathComponents(path).contains { $0 == ".Trash" || $0 == ".Trashes" }
            && FileManager.default.fileExists(atPath: path)
    }
}
