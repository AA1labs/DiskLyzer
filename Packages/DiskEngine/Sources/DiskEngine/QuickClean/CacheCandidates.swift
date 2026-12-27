import Foundation

/// A folder that may be offered, found by listing and not yet sized.
struct CacheCandidate: Sendable {
    /// Relative to the home folder.
    let relative: String
    let kind: QuickCleanKind
    var lock: QuickCleanLock?
    let owner: CacheOwner
}

private enum Examined: Sendable { case event(QuickCleanEvent), small(UInt64), nothing }

extension QuickClean {
    /// Smaller ones are not worth a row.
    static let smallestCache: UInt64 = 10_000_000
    /// After the fixed locations, so that item IDs stay unique.
    static let firstCandidateID = 1000
    private static let sizedAtOnce = 4

    /// Sizes the candidates, a few at a time, and says how many were too small to list.
    func report(_ candidates: [CacheCandidate], to continuation: AsyncStream<QuickCleanEvent>.Continuation,
                lookingAt: (String) -> Void) async {
        var small = 0
        var smallBytes: UInt64 = 0
        await withTaskGroup(of: Examined.self) { group in
            var next = 0
            var active = 0
            while true {
                while active < Self.sizedAtOnce, next < candidates.count, !Task.isCancelled {
                    let (candidate, id) = (candidates[next], NodeID(Self.firstCandidateID + next))
                    lookingAt(candidate.relative)
                    willLook?(candidate.relative)
                    guard group.addTaskUnlessCancelled(operation: { await self.examine(candidate, id: id) })
                    else { break }
                    next += 1
                    active += 1
                }
                guard let examined = await group.next() else { break }
                active -= 1
                switch examined {
                case .event(let event): if !Task.isCancelled { continuation.yield(event) }
                case .small(let bytes):
                    small += 1
                    smallBytes += bytes
                case .nothing: break
                }
            }
        }
        if !Task.isCancelled { continuation.yield(.smallLeftOut(count: small, bytes: smallBytes)) }
    }

    /// What is macOS's and cannot be read is left unsaid.
    private func examine(_ candidate: CacheCandidate, id: NodeID) async -> Examined {
        let path = home + "/" + candidate.relative
        func skipped(_ why: QuickCleanSkip) -> Examined {
            candidate.lock == nil ? .event(.skipped(path: path, why)) : .nothing
        }
        switch reach(candidate.relative) {
        case .absent: return .nothing
        case .refused(let why): return skipped(why)
        case .folder: break
        }
        switch await size(path, id: id, category: .caches) {
        case .skipped(let why): return skipped(why)
        case .empty: return .nothing
        case .item(let item, let files, let modified):
            guard item.bytes >= Self.smallestCache else { return .small(item.bytes) }
            var found = makeItem(item, kind: candidate.kind, owner: candidate.owner)
            (found.lock, found.fileCount, found.modified) = (candidate.lock, files, modified)
            return .event(.found(found))
        }
    }

    func makeItem(_ item: CollectedItem, kind: QuickCleanKind, owner: CacheOwner) -> QuickCleanItem {
        let open = QuickCleanLocation.inUse(owners: owner.ids, running: running)
            ?? QuickCleanLocation.inUse(names: owner.names, running: runningNames)
        var found = QuickCleanItem(item: item, category: .caches, runningApp: open, owners: owner.ids)
        (found.kind, found.names, found.isIdentified) = (kind, owner.names, owner.isIdentified)
        (found.appName, found.appPath) = (owner.appName, owner.appPath)
        (found.group, found.groupName) = (owner.group, owner.groupName)
        return found
    }

    /// The names in a real folder, sorted. Says why if it cannot be listed.
    func folders(in relative: String, to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [String] {
        let path = home + "/" + relative
        switch reach(relative) {
        case .absent: return []
        case .refused(let why):
            continuation.yield(.skipped(path: path, why))
            return []
        case .folder: break
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            continuation.yield(.skipped(path: path, .incomplete))
            return []
        }
        return names.sorted()
    }

    /// A folder, or something that must be reported as skipped. Files and vanished entries are not.
    func isReal(_ relative: String) -> Bool {
        if case .absent = reach(relative) { return false }
        return true
    }
}
