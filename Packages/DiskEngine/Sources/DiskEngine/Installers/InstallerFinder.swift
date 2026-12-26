import Foundation

/// Disk images and packages left in Downloads and Desktop. Nothing is opened or mounted.
public struct InstallerFinder: Sweeper {
    private static let types: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso", "ipsw"]
    /// Folders below Downloads or Desktop that are still looked into.
    private static let depth = 3

    private let home: String
    private let installed: @Sendable () async -> [InstalledApp]
    private let mounted: @Sendable () -> [String]?
    private let isLocal: @Sendable (String) -> Bool
    private let remover: FoundRemover

    public init(home: String = NSHomeDirectory(),
                installed: @escaping @Sendable () async -> [InstalledApp] = InstallerFinder.installedApps,
                mounted: @escaping @Sendable () -> [String]? = systemMountedImages, cleaner: Cleaner = Cleaner()) {
        self.init(home: home, installed: installed, mounted: mounted, cleaner: cleaner, protected: nil)
    }

    init(home: String, installed: @escaping @Sendable () async -> [InstalledApp],
         mounted: @escaping @Sendable () -> [String]?, cleaner: Cleaner, protected: ProtectedPaths?,
         isLocal: @escaping @Sendable (String) -> Bool = InstallerFinder.isDownloaded) {
        self.home = realPath(home) ?? home
        self.installed = installed
        self.mounted = mounted
        self.isLocal = isLocal
        remover = FoundRemover(cleaner: cleaner, protected: protected)
    }

    @Sendable public static func installedApps() async -> [InstalledApp] {
        (try? await AppDiscovery().installedApps(measureSizes: false).apps) ?? []
    }

    /// Not an iCloud file whose contents are still in the cloud.
    @Sendable static func isDownloaded(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && FileProbe.mayRead(flags: info.st_flags)
    }

    private var roots: [String] { [home + "/Downloads", home + "/Desktop"] }

    public func find() -> AsyncStream<SweepEvent> {
        events { await search($0) }
    }

    public func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        await remover.restore(report)
    }

    public func remove(_ items: [FoundItem]) async -> UninstallReport {
        let images = mounted().map(Self.identities)
        let folders = roots
        return await remover.remove(items) { item in
            guard folders.contains(where: { isPath(item.path, within: $0) }) else { return "This is protected." }
            guard Self.isDiskImage(item.path) else { return nil }
            guard let images else { return "Could not tell whether it is mounted." }
            return images.contains(item.identity) ? "It is mounted. Eject it first." : nil
        }
    }

    private static func isDiskImage(_ path: String) -> Bool {
        ["dmg", "iso"].contains((path as NSString).pathExtension.lowercased())
    }

    private static func identities(_ paths: [String]) -> Set<FileIdentity> {
        Set(paths.compactMap { path in
            var info = stat()
            return stat(path, &info) == 0 ? identity(of: info) : nil
        })
    }

    private struct Search {
        let output: AsyncStream<SweepEvent>.Continuation
        let apps: [String]
        let mounted: Set<FileIdentity>?
        var looked = 0
        var cloud = 0
        var unknownImages = 0
        /// Folders whose own permissions keep them shut.
        var closed: [String] = []
    }

    private func search(_ output: AsyncStream<SweepEvent>.Continuation) async {
        output.yield(.progress(SweepProgress(done: 0, total: 0, current: nil)))
        let apps = await installed().map(\.name)
        var search = Search(output: output, apps: apps, mounted: mounted().map(Self.identities))
        for root in roots { walk(root, depth: 0, &search) }
        if search.cloud > 0 {
            output.yield(.note("Only in iCloud and left out: \(search.cloud)."))
        }
        if search.unknownImages > 0 {
            output.yield(.note("Could not tell which disk images are mounted, so they were left out: "
                               + "\(search.unknownImages)."))
        }
        if !search.closed.isEmpty { output.yield(.note(Self.closedNote(search.closed))) }
        output.yield(.progress(SweepProgress(done: search.looked, total: search.looked, current: nil)))
    }

    private static func closedNote(_ folders: [String]) -> String {
        let why = folders.count == 1 ? "its permissions do not allow opening it"
            : "their permissions do not allow opening them"
        return "Left out, as \(why): " + folders.map { "\"\($0)\"" }.joined(separator: ", ") + "."
    }

    private func walk(_ folder: String, depth: Int, _ search: inout Search) {
        let file = (folder as NSString).lastPathComponent
        let names: [String]
        switch FolderListing(folder) {
        case .names(let found): names = found
        case .missing: return
        // Downloads and Desktop themselves are always reported.
        case .closed where depth > 0: return search.closed.append(file)
        case .closed, .unreadable:
            search.output.yield(.unreadable(file))
            return
        }
        // A Git repository is left alone.
        if depth > 0 && names.contains(".git") { return }
        for name in names.sorted() where !name.hasPrefix(".") {
            if Task.isCancelled { return }
            look(at: folder + "/" + name, depth: depth, &search)
        }
    }

    private func look(at path: String, depth: Int, _ search: inout Search) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return }
        search.looked += 1
        search.output.yield(.progress(SweepProgress(done: search.looked, total: 0, current: path)))
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        if Self.types.contains((path as NSString).pathExtension.lowercased()) {
            offer(path, info, &search)
        } else if isFolder && depth < Self.depth && !isPackageName(path) {
            if isLocal(path) { walk(path, depth: depth + 1, &search) } else { search.cloud += 1 }
        }
    }

    private func offer(_ path: String, _ info: stat, _ search: inout Search) {
        let file = (path as NSString).lastPathComponent
        guard isLocal(path) else { return search.cloud += 1 }
        if Self.isDiskImage(path) {
            guard let images = search.mounted else { return search.unknownImages += 1 }
            if images.contains(identity(of: info)) {
                search.output.yield(.note("\(file) is mounted, so it is left out. Eject it to list it."))
                return
            }
        }
        if (remover.protected ?? .system).covers(path) { return }
        do {
            let size = try ItemSizer().size(of: path)
            let created = Date(timeIntervalSince1970: TimeInterval(info.st_birthtimespec.tv_sec))
            search.output.yield(.found(FoundItem(
                path: path, kind: .installer, bytes: size.bytes, files: size.files, modified: size.modified,
                created: created, identity: identity(of: info), identifier: nil, group: nil, name: file,
                shared: nil, installedName: InstallerName.match(file, apps: search.apps))))
        } catch {
            // Sizing throws only when cancelled.
        }
    }
}
