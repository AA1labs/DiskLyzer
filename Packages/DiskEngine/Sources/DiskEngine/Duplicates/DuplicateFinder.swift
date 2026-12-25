import Foundation

/// Finds files with identical contents. It only reads, one file at a time, at low priority.
public struct DuplicateFinder: Sendable {
    /// Lets tests act between files.
    var willOpen: (@Sendable (String) -> Void)?

    public init() {}

    /// Groups arrive as they are confirmed, larger files first. Ending the iteration stops the search.
    public func find(in snapshot: DiskSnapshot, scope: NodeID = 0) -> AsyncStream<DuplicateEvent> {
        let willOpen = willOpen
        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                var search = DuplicateSearch(willOpen: willOpen) { continuation.yield($0) }
                // The only error is cancellation.
                try? FileHasher.withoutDownloads { try search.run(snapshot, scope: scope) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// The state of one search.
private struct DuplicateSearch {
    private let hasher = FileHasher()
    private let emit: (DuplicateEvent) -> Void
    private var skipped = DuplicateSkips()
    private var groups: [DuplicateGroup] = []
    private var done = 0
    private var total = 0

    init(willOpen: (@Sendable (String) -> Void)?, emit: @escaping (DuplicateEvent) -> Void) {
        hasher.willOpen = willOpen
        self.emit = emit
    }

    mutating func run(_ snapshot: DiskSnapshot, scope: NodeID) throws {
        let bySize = Dictionary(grouping: try candidates(snapshot, scope: scope), by: \.probe.size)
        let classes = bySize.filter { $0.key > 0 && $0.value.count > 1 }.sorted { $0.key > $1.key }
        total = classes.reduce(0) { $0 + $1.value.count }
        report()
        for (size, files) in classes {
            for similar in try split(files, whole: false) {
                for (digest, same) in try hashed(similar, whole: true) where same.count > 1 {
                    let group = DuplicateGroup(size: size, files: same, digest: digest)
                    groups.append(group)
                    emit(.group(group))
                }
            }
            done += files.count
            report()
        }
        try Task.checkCancellation()
        groups.sort { ($0.reclaimableBytes, $0.size) > ($1.reclaimableBytes, $1.size) }
        emit(.finished(DuplicateReport(groups: groups, skipped: skipped)))
    }

    private func report() {
        emit(.progress(DuplicateProgress(
            filesDone: done, filesTotal: total, bytesRead: hasher.bytesRead, skipped: skipped)))
    }

    /// The files that may be compared, one for each inode.
    private mutating func candidates(_ snapshot: DiskSnapshot, scope: NodeID) throws -> [DuplicateFile] {
        let exclusions = DuplicateExclusions(snapshot)
        var ids: [NodeID] = []
        snapshot.forEachFile(in: scope) { ids.append($0) }
        var seen: Set<FileIdentity> = []
        var out: [DuplicateFile] = []
        for id in ids {
            try Task.checkCancellation()
            if exclusions.reason(for: id) != nil {
                skipped.excluded += 1
                continue
            }
            do {
                let file = try candidate(id, in: snapshot)
                if seen.insert(file.probe.identity).inserted { out.append(file) }
            } catch {
                count(error)
            }
        }
        return out
    }

    private func candidate(_ id: NodeID, in snapshot: DiskSnapshot) throws(ProbeFailure) -> DuplicateFile {
        guard let path = snapshot.path(of: id) else { throw .unreadable }
        let probe = try FileProbe(path: path)
        let node = snapshot.nodes[Int(id)]
        guard probe.identity == snapshot.identity(of: id), probe.allocated == node.allocated,
              UInt32(clamping: probe.modified.seconds) == node.modified else { throw .changed }
        return DuplicateFile(
            id: id, path: path, allocated: probe.allocated,
            modified: Date(timeIntervalSince1970: TimeInterval(probe.modified.seconds)),
            sharesStorage: probe.links > 1 || probe.clones > 1, probe: probe)
    }

    private mutating func split(_ files: [DuplicateFile], whole: Bool) throws -> [[DuplicateFile]] {
        try hashed(files, whole: whole).map(\.files).filter { $0.count > 1 }
    }

    private mutating func hashed(_ files: [DuplicateFile], whole: Bool) throws
        -> [(digest: Data, files: [DuplicateFile])] {
        var byDigest: [Data: [DuplicateFile]] = [:]
        var order: [Data] = []
        for file in files {
            try Task.checkCancellation()
            do {
                let digest = try hasher.digest(file.path, file.probe, whole: whole)
                if byDigest[digest] == nil { order.append(digest) }
                byDigest[digest, default: []].append(file)
            } catch let failure as ProbeFailure {
                count(failure)
            }
        }
        return order.map { ($0, byDigest[$0] ?? []) }
    }

    private mutating func count(_ failure: ProbeFailure) {
        switch failure {
        case .changed: skipped.changed += 1
        case .unreadable: skipped.unreadable += 1
        case .cloudOnly: skipped.cloudOnly += 1
        }
    }
}
