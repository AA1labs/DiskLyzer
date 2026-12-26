// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).
import Foundation
import Synchronization

/// Lets the app act on a running scan.
public final class ScanControl: Sendable {
    private let skip = Mutex<(@Sendable () -> Void)?>(nil)
    private let wanted = Mutex<NodeID?>(nil)

    public init() {}

    /// Gives up on the folders that the scan is stuck on. They are reported as unreadable.
    public func skipWaiting() {
        let action = skip.withLock { $0 }
        action?()
    }

    /// Reads the folders at or below `id` before the rest. Nil returns to the usual order, and
    /// an unknown or finished folder changes nothing.
    public func prioritize(_ id: NodeID?) { wanted.withLock { $0 = id } }

    public var priority: NodeID? { wanted.withLock { $0 } }

    func attach(_ action: @escaping @Sendable () -> Void) { skip.withLock { $0 = action } }
}

/// The work queue and the tree of one scan. Everything mutable is guarded by `lock`.
final class ScanSession: @unchecked Sendable {
    private struct PendingListing {
        let job: WorkQueue.Job
        let began: ContinuousClock.Instant
    }

    private let lock = NSCondition()
    private let hooks: ScanHooks
    private let clock = ContinuousClock()
    private let control: ScanControl
    private var queue = WorkQueue()
    private var isRootListed = false
    private var builder: TreeBuilder?
    /// Folders queued or being listed. The scan is over at zero.
    private var open = 0
    /// The folders being listed, by ticket. A ticket that is gone was abandoned.
    private var active: [Int: PendingListing] = [:]
    private var tickets = 0
    private var lastFinished: ContinuousClock.Instant
    private var stopped = false
    private let plan: RescanPlan?
    /// The folders a rescan read from the disk. Complete once `run` has returned.
    private(set) var fresh: [(new: NodeID, old: NodeID?)] = []

    init(hooks: ScanHooks, control: ScanControl, plan: RescanPlan? = nil) {
        self.plan = plan
        self.hooks = hooks
        self.control = control
        lastFinished = clock.now
    }

    func stop() {
        lock.withLock {
            stopped = true
            lock.broadcast()
        }
    }

    /// Records every stuck folder as unreadable and replaces the workers that hold them. A
    /// thread blocked in the kernel cannot be interrupted, so it is left behind.
    func skipWaiting() {
        lock.lock()
        defer { lock.unlock() }
        let now = clock.now
        let stuck = active.filter { now - $0.value.began >= hooks.stallAfter }
        guard !stopped, !stuck.isEmpty else { return }
        for (ticket, listing) in stuck {
            active[ticket] = nil
            _ = builder?.add(Listing(denied: true), to: listing.job.id)
            queue.done(listing.job)
            isRootListed = isRootListed || listing.job.id == 0
            open -= 1
            if open > 0 { startWorker() }
        }
        lastFinished = now
        lock.broadcast()
    }

    /// Reads everything below `root`, sending partial updates, and returns the final one. Nil if
    /// stopped.
    func run(_ start: TreeBuilder, root: String, workers: Int, send: (ScanUpdate) -> Void) -> ScanUpdate? {
        lock.lock()
        builder = start
        queue.push([WorkQueue.Job(id: 0, top: 0, path: Array(root.utf8), old: plan == nil ? nil : 0)])
        open = 1
        lastFinished = clock.now
        lock.unlock()
        for _ in 0..<workers { startWorker() }
        return report(send)
    }

    private func startWorker() {
        let thread = Thread { self.work() }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// The path of the longest-running listing, if nothing has finished for a while.
    private func waitingOn() -> String? {
        guard clock.now - lastFinished >= hooks.stallAfter,
              let oldest = active.min(by: { $0.value.began < $1.value.began }) else { return nil }
        return String(decoding: oldest.value.job.path, as: UTF8.self)
    }

    /// The path of the listing that started last.
    private func currentFolder() -> String? {
        active.max(by: { $0.key < $1.key }).map { String(decoding: $0.value.job.path, as: UTF8.self) }
    }

    private func report(_ send: (ScanUpdate) -> Void) -> ScanUpdate? {
        var interval = hooks.interval
        var last = clock.now
        var reported: String?
        var sentRoot = false
        lock.lock()
        while open > 0 && !stopped {
            _ = lock.wait(until: Date(timeIntervalSinceNow: 0.02))
            guard open > 0, !stopped else { break }
            let waiting = waitingOn()
            // The root's folders are shown as soon as they are known.
            let isFirst = isRootListed && !sentRoot
            guard isFirst || waiting != reported || clock.now - last >= interval else { continue }
            sentRoot = isRootListed
            let began = clock.now
            let update = partialUpdate(waitingOn: waiting)
            // Building updates may take at most a tenth of the time.
            interval = max(hooks.interval, (clock.now - began) * 10)
            last = clock.now
            reported = waiting
            lock.unlock()
            if let update { send(update) }
            lock.lock()
        }
        let snapshot = stopped ? nil : builder?.finished()
        let finished = queue.finished
        builder = nil
        lock.unlock()
        return snapshot.map {
            ScanUpdate(snapshot: $0, isComplete: true, waitingOn: nil, currentFolder: nil, finishedFolders: finished)
        }
    }

    /// Called with the lock held.
    private func partialUpdate(waitingOn: String?) -> ScanUpdate? {
        builder.map {
            ScanUpdate(snapshot: $0.snapshot(), isComplete: false, waitingOn: waitingOn,
                       currentFolder: currentFolder(), finishedFolders: queue.finished)
        }
    }

    private func next() -> (ticket: Int, job: WorkQueue.Job)? {
        lock.lock()
        defer { lock.unlock() }
        while queue.isEmpty && open > 0 && !stopped { lock.wait() }
        guard !stopped else { return nil }
        applyPriority()
        guard let job = queue.pop() else { return nil }
        tickets += 1
        active[tickets] = PendingListing(job: job, began: clock.now)
        return (tickets, job)
    }

    /// Called with the lock held, so that asking for a priority never waits for the scan.
    private func applyPriority() {
        let wanted = control.priority
        guard wanted != queue.priority, let builder else { return }
        queue.prioritize(wanted) { id in wanted.map { builder.isWithin(id, $0) } ?? false }
    }

    private func isAbandoned(_ ticket: Int) -> Bool { lock.withLock { stopped || active[ticket] == nil } }

    private func work() {
        let reader = BulkReader()
        while let (ticket, job) = next() {
            let remembered = job.old.flatMap { plan?.remembered($0, at: job.path) }
            let listing: Listing
            let olds: [NodeID?]
            if let remembered {
                (listing, olds) = remembered
            } else {
                hooks.willList?(String(decoding: job.path, as: UTF8.self))
                listing = reader.list(job.path) { self.isAbandoned(ticket) }
                olds = plan?.matches(for: listing, of: job.old, at: job.path) ?? []
            }
            // An abandoned worker has been replaced, so it ends here.
            guard add(listing, olds: olds, isFresh: remembered == nil, of: job, ticket: ticket) else { return }
        }
    }

    private func add(_ listing: Listing, olds: [NodeID?], isFresh: Bool, of job: WorkQueue.Job, ticket: Int) -> Bool {
        // Paths are built before taking the lock.
        let prefix = job.path.last == UInt8(ascii: "/") ? job.path : job.path + [UInt8(ascii: "/")]
        let paths: [(Int, [UInt8])] = listing.kids.enumerated().compactMap { index, kid in
            kid.isFolder ? (index, prefix + listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]) : nil
        }
        lock.lock()
        defer { lock.unlock() }
        guard active.removeValue(forKey: ticket) != nil, !stopped, let ids = builder?.add(listing, to: job.id)
        else { return false }
        if isFresh && plan != nil { fresh.append((job.id, job.old)) }
        let urgent = queue.priority.map { builder?.isWithin(job.id, $0) ?? false } ?? false
        queue.push(paths.map {
            WorkQueue.Job(id: ids[$0.0], top: job.id == 0 ? ids[$0.0] : job.top, path: $0.1,
                          old: olds.isEmpty ? nil : olds[$0.0])
        }, urgent: urgent)
        queue.done(job)
        isRootListed = isRootListed || job.id == 0
        open += paths.count - 1
        lastFinished = clock.now
        // The reporter is woken by its timeout, or when the scan is over.
        if !paths.isEmpty || open == 0 { lock.broadcast() }
        return true
    }
}
