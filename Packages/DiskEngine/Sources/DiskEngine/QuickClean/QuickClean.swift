import Foundation

/// Sizes a fixed list of safe caches in the home folder, then other caches and old logs, without
/// scanning the disk.
public struct QuickClean: Sendable {
    let home: String
    private let trash: String
    let running: Set<String>
    /// The installed apps, to name whose cache a folder is.
    let apps: [InstalledApp]
    let protected: ProtectedPaths?
    /// The names of running apps, for folders no identifier is known for.
    let runningNames: Set<String>
    /// Looking into sandboxed apps asks about other apps' data unless Full Disk Access is on.
    let includesContainers: Bool
    /// Lets tests act between locations.
    var willLook: (@Sendable (String) -> Void)?

    public init(runningBundleIDs: Set<String>, home: String = NSHomeDirectory(), apps: [InstalledApp] = [],
                runningNames: Set<String> = [], includesContainers: Bool = false) {
        self.init(home: home, trash: home + "/.Trash", runningBundleIDs: runningBundleIDs, protected: nil,
                  apps: apps, runningNames: runningNames, includesContainers: includesContainers)
    }

    init(home: String, trash: String, runningBundleIDs: Set<String>, protected: ProtectedPaths?,
         apps: [InstalledApp] = [], runningNames: Set<String> = [], includesContainers: Bool = false) {
        self.apps = apps
        self.runningNames = runningNames
        self.includesContainers = includesContainers
        let real = realpath(home, nil)
        defer { free(real) }
        self.home = real.map { String(cString: $0) } ?? home
        self.trash = trash
        running = runningBundleIDs
        self.protected = protected
    }

    /// The fixed places that are looked at, relative to the home folder.
    public static var locationPaths: [String] { QuickCleanLocation.all.map(\.path) }

    /// One result per location as it is sized, then the other caches, the old logs and the Trash. Progress
    /// comes before each place and once at the end. Ending the iteration stops the work.
    public func find() -> AsyncStream<QuickCleanEvent> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await search(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func search(_ continuation: AsyncStream<QuickCleanEvent>.Continuation) async {
        // Listed first, so that the total is known before any sizing.
        let candidates = appCacheCandidates(to: continuation) + webCacheCandidates(to: continuation)
            + containerCandidates(to: continuation)
        let logs = hasLogs
        let total = QuickCleanLocation.all.count + candidates.count + (logs ? 1 : 0) + 1
        var done = 0
        func look(at place: String?) {
            continuation.yield(.progress(QuickCleanProgress(done: done, total: total, current: place)))
            done += 1
        }
        for (index, location) in QuickCleanLocation.all.enumerated() where !Task.isCancelled {
            look(at: location.path)
            let event = await self.look(at: location, id: NodeID(index + 1))
            if let event, !Task.isCancelled { continuation.yield(event) }
        }
        await report(candidates, to: continuation) { look(at: $0) }
        guard !Task.isCancelled else { return }
        if logs {
            look(at: Self.logsPlace)
            willLook?(Self.logsPlace)
            reportLogs(firstID: Self.firstCandidateID + candidates.count, to: continuation)
        }
        guard !Task.isCancelled else { return }
        look(at: "Trash")
        reportTrash(to: continuation)
        look(at: nil)
    }

    enum Reach { case folder, absent, refused(QuickCleanSkip) }

    /// Follows the location from the home folder, one real folder at a time.
    func reach(_ relative: String) -> Reach {
        var info = stat()
        guard lstat(home, &info) == 0 else { return .absent }
        let device = info.st_dev
        var path = home
        for part in pathComponents(relative) {
            path += "/" + part
            guard lstat(path, &info) == 0 else { return errno == ENOENT ? .absent : .refused(.incomplete) }
            if info.st_mode & S_IFMT == S_IFLNK { return .refused(.link) }
            if info.st_mode & S_IFMT != S_IFDIR { return .absent }
            // Listing a cloud folder would download it.
            if !FileProbe.mayRead(flags: info.st_flags) { return .refused(.cloudOnly) }
            if info.st_dev != device { return .refused(.otherVolume) }
        }
        return .folder
    }

    private func look(at location: QuickCleanLocation, id: NodeID) async -> QuickCleanEvent? {
        guard let category = location.category, category.verdict == .safe else { return nil }
        let path = home + "/" + location.path
        switch reach(location.path) {
        case .absent: return nil
        case .refused(let why): return .skipped(path: path, why)
        case .folder: break
        }
        willLook?(location.path)
        switch await size(path, id: id, category: category) {
        case .skipped(let why): return .skipped(path: path, why)
        case .empty: return nil
        case .item(let item, let files, let modified):
            let owners = [(path as NSString).lastPathComponent] + location.owners
            let open = QuickCleanLocation.inUse(owners: owners, running: running)
            var found = QuickCleanItem(item: item, category: category, runningApp: open, owners: owners)
            (found.location, found.fileCount, found.modified) = (location.path, files, modified)
            found.kind = .tool
            return .found(found)
        }
    }

    enum Sized {
        case item(CollectedItem, files: Int, modified: Date?), empty, skipped(QuickCleanSkip)
    }

    /// Reads a folder in full and refuses it unless all of it may be removed.
    func size(_ path: String, id: NodeID, category: Category) async -> Sized {
        guard let snapshot = await scan(path), let info = snapshot.info(0),
              let identity = snapshot.identity(of: 0) else { return .skipped(.incomplete) }
        if snapshot.containsProtected(0) { return .skipped(.protected) }
        if info.isIncomplete { return .skipped(.incomplete) }
        if info.bytes == 0 { return .empty }
        let assessment = Assessment(
            verdict: category.verdict, category: category, reason: category.reason, remedy: category.remedy)
        let item = CollectedItem(id: id, path: path, bytes: info.bytes, identity: identity,
                                 assessment: assessment, contents: snapshot.contents(of: 0))
        return .item(item, files: info.fileCount, modified: info.modified)
    }

    private func scan(_ path: String) async -> DiskSnapshot? {
        let scanner = protected.map { DiskScanner(protected: $0) } ?? DiskScanner()
        var last: ScanUpdate?
        do {
            for try await update in scanner.scan(root: URL(fileURLWithPath: path)) { last = update }
        } catch {
            return nil
        }
        return last.flatMap { $0.isComplete ? $0.snapshot : nil }
    }

    private func reportTrash(to continuation: AsyncStream<QuickCleanEvent>.Continuation) {
        do {
            let bytes = try trashSize()
            if !Task.isCancelled { continuation.yield(.trash(bytes: bytes)) }
        } catch {
            // Sizing throws only when cancelled.
        }
    }

    /// Nil inside if the Trash cannot be read in full.
    private func trashSize() throws -> UInt64? {
        var info = stat()
        guard lstat(trash, &info) == 0 else { return errno == ENOENT ? 0 : nil }
        guard info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let size = try ItemSizer().size(of: trash)
        return size.denied ? nil : size.bytes
    }

    /// Deletes for good, one item after another with all the cleaner's checks, and measures what
    /// that freed. Items whose app was running and locked items are left alone, as are those
    /// `mayRemove` refuses when their turn comes.
    public func delete(
        _ items: [QuickCleanItem], cleaner: Cleaner = Cleaner(),
        freeSpace: @Sendable (String) -> UInt64? = QuickClean.volumeFreeSpace,
        mayRemove: @Sendable (Int, QuickCleanItem) async -> Bool = { _, _ in true }
    ) async -> QuickCleanRemoval {
        let before = freeSpace(home)
        var results: [RemovalResult] = []
        for (index, item) in items.filter({ $0.runningApp == nil && $0.lock == nil }).enumerated() {
            guard await mayRemove(index, item) else { continue }
            results += await cleaner.remove([item.item], method: .permanent)
        }
        let after = freeSpace(home)
        let freed = before.flatMap { before in after.map { $0 > before ? $0 - before : 0 } }
        return QuickCleanRemoval(results: results, freedBytes: freed)
    }

    /// Free space right now, without the caching of URL resource values.
    @Sendable public static func volumeFreeSpace(_ path: String) -> UInt64? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return UInt64(info.f_bavail) * UInt64(info.f_bsize)
    }
}
