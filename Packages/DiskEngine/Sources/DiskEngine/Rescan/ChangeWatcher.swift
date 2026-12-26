import CoreServices
import Foundation
import Synchronization

public enum WatchState: Sendable { case catchingUp, ready, unusable }

/// What knows which folders changed since a scan.
public protocol ChangeSource: AnyObject, Sendable {
    var state: WatchState { get }
    /// Nil if the list cannot be trusted or is not complete yet.
    func changes() async -> ScanChanges?
}

struct FileEvent: Sendable {
    let path: [UInt8]
    let flags: UInt32
}

protocol EventSource: Sendable {
    func start(root: String, since: UInt64, handler: @escaping @Sendable ([FileEvent]) -> Void) -> Bool
    /// Returns once what has happened so far has reached the handler.
    func flush()
    func stop()
}

/// Gathers the changed folders below a root from the file system's events.
public final class ChangeWatcher: ChangeSource {
    private struct Gathered {
        var changes = ScanChanges()
        var caughtUp = false
        var lost = false
    }

    private let gathered = Mutex(Gathered())
    private let source: any EventSource
    private let started = ContinuousClock.now
    private let replayLimit: Duration
    private let folderLimit: Int

    public static func currentEventID() -> UInt64 { FSEventsGetCurrentEventId() }

    /// Watches `root`, beginning with what happened after the event `since`.
    public convenience init(root: String, since: UInt64) {
        self.init(root: root, since: since, source: FSEventSource())
    }

    init(root: String, since: UInt64, source: any EventSource, folderLimit: Int = 200_000,
         replayLimit: Duration = .seconds(60)) {
        self.source = source
        self.folderLimit = folderLimit
        self.replayLimit = replayLimit
        let isStarted = source.start(root: root, since: since) { [weak self] in self?.take($0) }
        if !isStarted { gathered.withLock { $0.lost = true } }
    }

    deinit { source.stop() }

    private func take(_ events: [FileEvent]) {
        let fatal = kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
            | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged
        gathered.withLock { state in
            for event in events where !state.lost {
                let flags = Int(event.flags)
                if flags & fatal != 0 {
                    state.lost = true
                } else if flags & kFSEventStreamEventFlagHistoryDone != 0 {
                    state.caughtUp = true
                } else {
                    let path = ScanChanges.trimmed(event.path)
                    if flags & (kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount) != 0 {
                        let end = path.lastIndex(of: UInt8(ascii: "/")) ?? 0
                        state.changes.folders.insert(Array(path[..<max(end, 1)]))
                    } else if flags & kFSEventStreamEventFlagMustScanSubDirs != 0 {
                        state.changes.subtrees.insert(path)
                    } else {
                        state.changes.folders.insert(path)
                    }
                    if state.changes.folders.count + state.changes.subtrees.count > folderLimit { state.lost = true }
                }
                if state.lost { state.changes = ScanChanges() }
            }
        }
    }

    public var state: WatchState {
        let late = ContinuousClock.now - started >= replayLimit
        return gathered.withLock { state in
            if !state.caughtUp && late { state.lost = true }
            return state.lost ? .unusable : state.caughtUp ? .ready : .catchingUp
        }
    }

    public func changes() async -> ScanChanges? {
        guard state == .ready else { return nil }
        let source = source
        // Taken before the flush, so that nothing falls between this list and the next.
        let through = Self.currentEventID()
        await Task.detached { source.flush() }.value
        guard state == .ready else { return nil }
        var changes = gathered.withLock { $0.changes }
        changes.through = through
        return changes
    }
}
