import Foundation
import Synchronization

/// The sessions of one rescan, one for each pass, so that ending it stops whichever is running.
private final class Passes: Sendable {
    private let state = Mutex<(session: ScanSession?, stopped: Bool)>((nil, false))

    func start(_ session: ScanSession) {
        if state.withLock({ value in
            value.session = session
            return value.stopped
        }) { session.stop() }
    }

    func stop() {
        let session = state.withLock { value in
            value.stopped = true
            return value.session
        }
        session?.stop()
    }

    func skipWaiting() { state.withLock { $0.session }?.skipWaiting() }

    var isStopped: Bool { state.withLock { $0.stopped } }
}

extension DiskScanner {
    /// Like `scan`, but only what `changes` names is read again and the rest is taken from `old`.
    /// Where that cannot give the figures of a full scan, everything is read, in the same stream.
    public func rescan(from old: DiskSnapshot, changes: ScanChanges, control: ScanControl? = nil)
        -> AsyncThrowingStream<ScanUpdate, Error> {
        let (workers, protected, hooks, environment) = (workers, protected, hooks, environment)
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let passes = Passes()
            let control = control ?? ScanControl()
            continuation.onTermination = { _ in passes.stop() }
            control.attach { [weak passes] in passes?.skipWaiting() }
            let thread = Thread {
                do {
                    let start = try Root(URL(fileURLWithPath: old.rootPath))
                    let rules = protected ?? .system(scanning: start.path)
                    let pass = { (plan: RescanPlan?, origin: ScanOrigin) in
                        let session = ScanSession(hooks: hooks, control: control, plan: plan)
                        passes.start(session)
                        let builder = TreeBuilder(
                            rootPath: start.path, protected: rules, identity: start.identity, origin: origin)
                        return (session.run(builder, root: start.path, workers: workers) { continuation.yield($0) },
                                session)
                    }
                    var audit = SharedAudit(old)
                    var plan = environment.allows(old, root: start.identity)
                        ? RescanPlan(old: old, changes: changes, limit: environment.changeLimit) : nil
                    var done = false
                    // Each pass may show more folders that must be read.
                    for _ in 0..<4 where !done && !passes.isStopped {
                        guard let current = plan else { break }
                        let origin = environment.origin(
                            of: start.identity.device, through: changes.through,
                            lastFull: old.recipe?.origin.lastFull)
                        let (result, session) = pass(current, origin)
                        guard let result else { break }
                        let checked = audit.check(result.snapshot, fresh: session.fresh)
                        let more = checked.more.subtracting(current.forced)
                            .subtracting(session.fresh.compactMap(\.old))
                        let uncertain = (old.recipe?.uncertain ?? 0) + checked.uncertain
                        if uncertain > environment.uncertainLimit {
                            plan = nil
                        } else if !more.isEmpty {
                            plan?.forced.formUnion(more)
                        } else {
                            var snapshot = result.snapshot
                            snapshot.recipe?.uncertain = uncertain
                            snapshot.isFastRescan = true
                            continuation.yield(ScanUpdate(snapshot: snapshot, isComplete: true, waitingOn: nil,
                                                          currentFolder: nil, finishedFolders: result.finishedFolders))
                            done = true
                        }
                    }
                    if !done && !passes.isStopped,
                       let result = pass(nil, environment.origin(of: start.identity.device)).0 {
                        continuation.yield(result)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                hooks.didStop?()
            }
            thread.start()
        }
    }
}
