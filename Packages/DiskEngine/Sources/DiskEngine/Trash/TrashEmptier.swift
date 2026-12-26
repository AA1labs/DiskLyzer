import Foundation

/// One entry at the top of the Trash, as it was when looked at.
public struct TrashEntry: Sendable, Identifiable, Hashable {
    public let name: String
    public let bytes: UInt64
    let identity: FileIdentity
    let isLink: Bool
    public var id: String { name }
}

/// What was in the Trash when the user was asked.
public struct TrashContents: Sendable, Equatable {
    /// Largest first.
    public let entries: [TrashEntry]
    public var bytes: UInt64 { entries.reduce(0) { $0 + $1.bytes } }
}

public enum TrashLookError: Error, LocalizedError, Equatable {
    case notAFolder, notOwned, unreadable

    public var errorDescription: String? {
        switch self {
        case .notAFolder: "The Trash is not an ordinary folder, so it is left alone."
        case .notOwned: "The Trash folder belongs to another user, so it is left alone."
        case .unreadable:
            "The Trash cannot be read. Allow DiskLyzer in Full Disk Access, then try again."
        }
    }
}

public struct TrashProgress: Sendable, Equatable {
    public let done, total: Int
    public let freedBytes: UInt64

    public init(done: Int, total: Int, freedBytes: UInt64) {
        self.done = done
        self.total = total
        self.freedBytes = freedBytes
    }
}

public struct TrashReport: Sendable, Equatable {
    public struct Kept: Sendable, Identifiable, Equatable {
        public let name, reason: String
        /// Kept only because this user may not delete it, which Finder can after a password.
        public var noPermission = false
        public var id: String { name }
    }

    public let removed: Int
    public let kept: [Kept]
    /// Items that came into the Trash after it was looked at. They stay.
    public let arrived: Int
    public let freedBytes: UInt64
    public let stopped: Bool
}

/// Empties the user's Trash on the startup disk, one listed item at a time. The folder itself stays.
/// Links are never followed and other volumes never entered. Nothing is unlocked.
public struct TrashEmptier: Sendable {
    private let folder: String
    private let cleaner = Cleaner()

    public init(folder: String = NSHomeDirectory() + "/.Trash") {
        self.folder = folder
    }

    public func look() async throws -> TrashContents {
        try await Task.detached(priority: .userInitiated) { try list() }.value
    }

    /// Deletes for good exactly what `contents` lists, as long as each is still the same item.
    /// `shouldStop` is asked between items.
    public func empty(_ contents: TrashContents, shouldStop: @escaping @Sendable () -> Bool = { false },
                      progress: @escaping @Sendable (TrashProgress) -> Void = { _ in }) async -> TrashReport {
        await Task.detached(priority: .userInitiated) {
            delete(contents, shouldStop: shouldStop, progress: progress)
        }.value
    }

    private func names() throws -> [String] {
        var info = stat()
        guard lstat(folder, &info) == 0 else {
            if errno == ENOENT { return [] }
            throw TrashLookError.unreadable
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw TrashLookError.notAFolder }
        guard info.st_uid == getuid() else { throw TrashLookError.notOwned }
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder)
        } catch {
            throw TrashLookError.unreadable
        }
    }

    private func list() throws -> TrashContents {
        let sizer = ItemSizer()
        let entries = try names().compactMap { name -> TrashEntry? in
            var info = stat()
            guard lstat(folder + "/" + name, &info) == 0 else { return nil }
            let size = try sizer.size(of: folder + "/" + name)
            return TrashEntry(name: name, bytes: size.bytes, identity: identity(of: info),
                              isLink: info.st_mode & S_IFMT == S_IFLNK)
        }
        return TrashContents(entries: entries.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) })
    }

    private func delete(_ contents: TrashContents, shouldStop: @Sendable () -> Bool,
                        progress: @Sendable (TrashProgress) -> Void) -> TrashReport {
        var removed = 0
        var freed: UInt64 = 0
        var kept: [TrashReport.Kept] = []
        var stopped = false
        // Checked again, as the folder could have been swapped since it was looked at.
        do {
            _ = try names()
        } catch {
            let all = contents.entries.map { TrashReport.Kept(name: $0.name, reason: error.localizedDescription) }
            return TrashReport(removed: 0, kept: all, arrived: 0, freedBytes: 0, stopped: false)
        }
        for (index, entry) in contents.entries.enumerated() {
            if shouldStop() {
                stopped = true
                break
            }
            do {
                try discard(entry)
                removed += 1
                freed += entry.bytes
            } catch {
                kept.append(TrashReport.Kept(name: entry.name, reason: reason(entry, error),
                                             noPermission: isForbidden(entry, error)))
                // Part of it may have gone before the error.
                freed += gone(of: entry)
            }
            progress(TrashProgress(done: index + 1, total: contents.entries.count, freedBytes: freed))
        }
        return TrashReport(removed: removed, kept: kept, arrived: arrived(since: contents),
                           freedBytes: freed, stopped: stopped)
    }

    private func discard(_ entry: TrashEntry) throws {
        let path = folder + "/" + entry.name
        guard entry.isLink else { return try cleaner.discard(path, identity: entry.identity) }
        var info = stat()
        guard lstat(path, &info) == 0, identity(of: info) == entry.identity else {
            throw RemovalFailure(message: "It changed since the Trash was looked at.")
        }
        // Removes the link itself, never what it points at.
        guard unlink(path) == 0 else {
            throw RemovalFailure(message: "Cannot delete it: \(String(cString: strerror(errno)))")
        }
    }

    private func reason(_ entry: TrashEntry, _ error: any Error) -> String {
        isLocked(entry) ? "It is locked. Unlock it in Finder first." : error.localizedDescription
    }

    private func isForbidden(_ entry: TrashEntry, _ error: any Error) -> Bool {
        let code = (error as? RemovalFailure)?.code
        return (code == EPERM || code == EACCES) && !isLocked(entry)
    }

    private func isLocked(_ entry: TrashEntry) -> Bool {
        var info = stat()
        return lstat(folder + "/" + entry.name, &info) == 0 && info.st_flags & UInt32(UF_IMMUTABLE) != 0
    }

    private func gone(of entry: TrashEntry) -> UInt64 {
        let left = (try? ItemSizer().size(of: folder + "/" + entry.name))?.bytes ?? entry.bytes
        return entry.bytes > left ? entry.bytes - left : 0
    }

    private func arrived(since contents: TrashContents) -> Int {
        let listed = Set(contents.entries.map(\.name))
        // A Trash that cannot be listed now has already been reported above.
        return ((try? names()) ?? []).filter { !listed.contains($0) }.count
    }
}
