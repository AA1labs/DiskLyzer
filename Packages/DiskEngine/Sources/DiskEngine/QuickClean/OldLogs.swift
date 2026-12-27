import Foundation

/// Log files nobody has written to for a month. Each is its own item.
extension QuickClean {
    static let logsPlace = "Library/Logs"
    static let logAge: TimeInterval = 30 * 24 * 60 * 60
    private static let deepestLog = 4
    private static let mostLogs = 5000

    private struct OldLog {
        /// Below the logs folder.
        let parts: [String]
        let path: String
        let identity: FileIdentity
        let contents: ScannedContents
        let modified: Date

        var bytes: UInt64 { contents.allocated }
    }

    var hasLogs: Bool {
        if case .absent = reach(Self.logsPlace) { return false }
        return true
    }

    func reportLogs(firstID: Int, to continuation: AsyncStream<QuickCleanEvent>.Continuation) {
        let logs = oldLogs(to: continuation)
        for (index, log) in logs.enumerated() where !Task.isCancelled {
            let assessment = Assessment(verdict: .checkFirst, category: .caches,
                                        reason: "A log file older than 30 days.", remedy: nil)
            let item = CollectedItem(id: NodeID(firstID + index), path: log.path, bytes: log.bytes,
                                     identity: log.identity, assessment: assessment, contents: log.contents)
            var found = makeItem(item, kind: .log, owner: logOwner(log.parts))
            (found.fileCount, found.modified) = (1, log.modified)
            continuation.yield(.found(found))
        }
    }

    /// The largest, if there are very many.
    private func oldLogs(to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [OldLog] {
        let cutoff = Date(timeIntervalSinceNow: -Self.logAge)
        let kept = protected ?? .system(scanning: home)
        var logs: [OldLog] = []
        var queue: [[String]] = [[]]
        while let parts = queue.popLast(), !Task.isCancelled {
            let relative = ([Self.logsPlace] + parts).joined(separator: "/")
            let names = folders(in: relative, to: continuation)
            // A repository may hold work that exists nowhere else.
            if names.contains(where: { $0.lowercased() == ".git" }) { continue }
            for name in names where !name.hasPrefix(".") && !name.lowercased().contains("disklyzer") {
                let path = "\(home)/\(relative)/\(name)"
                let started = Stamp.now()
                var info = stat()
                guard lstat(path, &info) == 0, FileProbe.mayRead(flags: info.st_flags) else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFDIR where parts.count + 1 < Self.deepestLog:
                    queue.append(parts + [name])
                case S_IFREG:
                    let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
                    guard modified < cutoff, !kept.covers(path), isOnHomeVolume(info.st_dev),
                          let allocated = ContentsCheck.allocatedSize(path), allocated > 0 else { continue }
                    let contents = ScannedContents(
                        isFolder: false, files: 1, folders: 0, allocated: allocated,
                        newest: UInt32(clamping: info.st_mtimespec.tv_sec), started: started)
                    logs.append(OldLog(parts: parts + [name], path: path,
                                       identity: FileIdentity(device: info.st_dev, inode: info.st_ino),
                                       contents: contents, modified: modified))
                default: break
                }
            }
        }
        return Array(logs.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }.prefix(Self.mostLogs))
    }

    private func isOnHomeVolume(_ device: dev_t) -> Bool {
        var info = stat()
        return lstat(home, &info) == 0 && info.st_dev == device
    }

    /// The top folder under the logs. Files directly in it belong together.
    private func logOwner(_ parts: [String]) -> CacheOwner {
        guard parts.count > 1 else { return CacheOwner(group: "logs:", groupName: "Loose log files") }
        let top = parts[0]
        var owner = CacheOwner(names: [top], group: "logs:" + top.lowercased(), groupName: top)
        if let (app, ids) = installedApp(matching: top) {
            owner.ids = ids
            owner.names.append(app.name)
            (owner.appName, owner.appPath, owner.isIdentified) = (app.name, app.path, true)
            owner.groupName = app.name
        } else if let id = Self.alias(top) {
            owner.ids = [id]
        } else if Self.isBundleID(top) {
            (owner.ids, owner.isIdentified) = ([top], true)
        }
        return owner
    }
}
