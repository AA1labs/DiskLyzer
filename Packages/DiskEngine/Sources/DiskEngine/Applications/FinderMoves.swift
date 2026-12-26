import Foundation

/// The moves Finder carries out. Whatever it replies, the disk says what happened.
extension Uninstaller {
    /// Each app is checked again, and those that pass go in one call.
    func moveWithFinder(_ apps: [InstalledApp], _ rules: ProtectedPaths) async
        -> (results: [RemovalResult], skipped: [SkippedRemoval]) {
        var results: [RemovalResult] = []
        var skipped: [SkippedRemoval] = []
        var passed: [CollectedItem] = []
        for app in apps {
            if let reason = refusal(app, rules) {
                skipped.append(SkippedRemoval(path: app.path, reason: reason))
                continue
            }
            let item = collected(app.path, app.bytes ?? 0, app.identity)
            do {
                try cleaner.check(app.path, is: app.identity)
                passed.append(item)
            } catch {
                results.append(RemovalResult(item: item, error: error.localizedDescription, isPartial: false))
            }
        }
        guard !passed.isEmpty else { return (results, skipped) }
        let reason = await ask(passed.map { URL(fileURLWithPath: $0.path) })
        results += passed.map { outcome($0, reason: reason) }
        return (results, skipped)
    }

    /// Returns why it failed, if Finder said so.
    private func ask(_ urls: [URL]) async -> String? {
        guard let mover else { return nil }
        do {
            try await mover.trash(urls)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func outcome(_ item: CollectedItem, reason: String?) -> RemovalResult {
        var info = stat()
        guard lstat(item.path, &info) != 0, errno == ENOENT else {
            return RemovalResult(item: item, error: reason ?? "It was not moved.", isPartial: false)
        }
        return RemovalResult(item: item, error: nil, isPartial: false, trashed: placeInTrash(item.identity))
    }

    /// Finder renames what would collide, so it is found by what it is. Nil if the Trash
    /// cannot be read.
    private func placeInTrash(_ wanted: FileIdentity) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: trash)) ?? []
        return names.lazy.map { trash + "/" + $0 }
            .first { identityOnDisk($0) == wanted }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Puts back everything that went to the Trash. Returns what could not be.
    public func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        var failed: [SkippedRemoval] = []
        for result in report.results.reversed() where result.error == nil {
            let path = result.item.path
            guard let trashed = result.trashed else {
                failed.append(SkippedRemoval(path: path, reason: "Its place in the Trash is unknown."))
                continue
            }
            do {
                try await restore(result.item, from: trashed)
            } catch {
                failed.append(SkippedRemoval(path: path, reason: error.localizedDescription))
            }
        }
        return failed
    }

    private func restore(_ item: CollectedItem, from trashed: URL) async throws {
        // A folder that is not writable cannot be moved to another folder by this user.
        if mover == nil || !isUnwritableFolder(trashed.path) {
            do {
                return try await cleaner.restore(item, from: trashed)
            } catch RestoreError.noPermission where mover != nil {}
        }
        try await restoreWithFinder(item, from: trashed)
    }

    private func restoreWithFinder(_ item: CollectedItem, from trashed: URL) async throws {
        guard let mover else { throw RestoreError.noPermission }
        try cleaner.checkPutBack(item, from: trashed.path)
        let parent = (item.path as NSString).deletingLastPathComponent
        // Finder keeps the name it has in the Trash.
        let arrived = parent + "/" + trashed.lastPathComponent
        var info = stat()
        if arrived != item.path, lstat(arrived, &info) == 0 { throw RestoreError.nameTaken }
        // macOS renames a folder only for someone who may write in it, so one that Finder renamed
        // in the Trash could not get its name back. It stays where it is.
        if arrived != item.path, isUnwritableFolder(trashed.path) {
            throw RestoreError.failed("Its name in the Trash differs. Use Put Back in Finder.")
        }
        var refused: (any Error)?
        do {
            try await mover.move(trashed, URL(fileURLWithPath: parent, isDirectory: true))
        } catch {
            refused = error
        }
        guard identityOnDisk(arrived) == item.identity else {
            throw refused ?? RestoreError.failed("Finder did not move it.")
        }
        if arrived != item.path, renamex_np(arrived, item.path, UInt32(RENAME_EXCL)) != 0 {
            throw RestoreError.failed("It is back in its folder as \(trashed.lastPathComponent), not renamed.")
        }
        guard identityOnDisk(item.path) == item.identity else { throw RestoreError.replaced }
    }

    private func isUnwritableFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && access(path, W_OK) != 0
    }

    private func identityOnDisk(_ path: String) -> FileIdentity? {
        var info = stat()
        return lstat(path, &info) == 0 ? identity(of: info) : nil
    }
}
