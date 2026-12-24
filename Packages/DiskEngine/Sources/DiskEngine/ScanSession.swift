// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).
import Foundation
import Synchronization

/// Lets the app act on a running scan.
public final class ScanControl: Sendable {
    private let skip = Mutex<(@Sendable () -> Void)?>(nil)

    public init() {}

    /// Gives up on the folders that the scan is stuck on. They are reported as unreadable.
    public func skipWaiting() {
        let action = skip.withLock { $0 }
        action?()
    }

    func attach(_ action: @escaping @Sendable () -> Void) { skip.withLock { $0 = action } }
}

/// The work queue and the tree of one scan. Everything mutable is guarded by `lock`.
final class ScanSession: @unchecked Sendable {
    private struct Work {
        let id: NodeID
        let path: [UInt8]
    }

    private struct PendingListing {
        let job: Work
        let began: ContinuousClock.Instant
    }

    private let lock = NSCondition()
    private let hooks: ScanHooks
    private let clock = ContinuousClock()
    private var queue: [Work] = []
    private var builder: TreeBuilder?
    /// Folders queued or being listed. The scan is over at zero.
    private var open = 0
    /// The folders being listed, by ticket. A ticket that is gone was abandoned.
    private var active: [Int: PendingListing] = [:]
    private var tickets = 0
    private var lastFinished: ContinuousClock.Instant
    private var stopped = false

    init(hooks: ScanHooks) {
        self.hooks = hooks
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
            open -= 1
            if open > 0 { startWorker() }
        }
        lastFinished = now
        lock.broadcast()
    }

    /// Reads everything below `root` and returns when the last update was sent.
    func run(_ start: TreeBuilder, root: String, workers: Int, send: (ScanUpdate) -> Void) {
        lock.lock()
        builder = start
        queue = [Work(id: 0, path: Array(root.utf8))]
        open = 1
        lastFinished = clock.now
        lock.unlock()
        for _ in 0..<workers { startWorker() }
        report(send)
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

    private func report(_ send: (ScanUpdate) -> Void) {
        var interval = hooks.interval
        var last = clock.now
        var reported: String?
        lock.lock()
        while open > 0 && !stopped {
            _ = lock.wait(until: Date(timeIntervalSinceNow: 0.02))
            guard open > 0, !stopped else { break }
            let waiting = waitingOn()
            guard waiting != reported || clock.now - last >= interval else { continue }
            let began = clock.now
            let snapshot = builder?.snapshot()
            // Building updates may take at most a tenth of the time.
            interval = max(hooks.interval, (clock.now - began) * 10)
            last = clock.now
            reported = waiting
            let current = currentFolder()
            lock.unlock()
            if let snapshot {
                send(ScanUpdate(snapshot: snapshot, isComplete: false, waitingOn: waiting, currentFolder: current))
            }
            lock.lock()
        }
        let snapshot = stopped ? nil : builder?.finished()
        builder = nil
        lock.unlock()
        if let snapshot {
            send(ScanUpdate(snapshot: snapshot, isComplete: true, waitingOn: nil, currentFolder: nil))
        }
    }

    private func next() -> (ticket: Int, job: Work)? {
        lock.lock()
        defer { lock.unlock() }
        while queue.isEmpty && open > 0 && !stopped { lock.wait() }
        guard !stopped, let job = queue.popLast() else { return nil }
        tickets += 1
        active[tickets] = PendingListing(job: job, began: clock.now)
        return (tickets, job)
    }

    private func isAbandoned(_ ticket: Int) -> Bool { lock.withLock { stopped || active[ticket] == nil } }

    private func work() {
        let reader = BulkReader()
        while let (ticket, job) = next() {
            hooks.willList?(String(decoding: job.path, as: UTF8.self))
            let listing = reader.list(job.path) { self.isAbandoned(ticket) }
            // An abandoned worker has been replaced, so it ends here.
            guard add(listing, of: job, ticket: ticket) else { return }
        }
    }

    private func add(_ listing: Listing, of job: Work, ticket: Int) -> Bool {
        // Paths are built before taking the lock.
        let prefix = job.path.last == UInt8(ascii: "/") ? job.path : job.path + [UInt8(ascii: "/")]
        let paths: [(Int, [UInt8])] = listing.kids.enumerated().compactMap { index, kid in
            kid.isFolder ? (index, prefix + listing.names[kid.nameAt..<kid.nameAt + kid.nameLength]) : nil
        }
        lock.lock()
        defer { lock.unlock() }
        guard active.removeValue(forKey: ticket) != nil, !stopped, let ids = builder?.add(listing, to: job.id)
        else { return false }
        queue.append(contentsOf: paths.map { Work(id: ids[$0.0], path: $0.1) })
        open += paths.count - 1
        lastFinished = clock.now
        // The reporter is woken by its timeout, or when the scan is over.
        if !paths.isEmpty || open == 0 { lock.broadcast() }
        return true
    }
}
