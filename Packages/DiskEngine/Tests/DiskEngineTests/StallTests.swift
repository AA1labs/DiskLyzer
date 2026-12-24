import Foundation
import Synchronization
import Testing
@testable import DiskEngine

/// Blocks the first listing of chosen folders until the test lets it go.
private final class Gates: Sendable {
    private let semaphores: [String: DispatchSemaphore]
    private let entered = Mutex<[String]>([])
    var blocked: [String] { entered.withLock { $0 } }

    init(_ paths: [String]) {
        semaphores = Dictionary(uniqueKeysWithValues: paths.map { ($0, DispatchSemaphore(value: 0)) })
    }

    func pass(_ path: String) {
        guard let semaphore = semaphores[path] else { return }
        entered.withLock { $0.append(path) }
        semaphore.wait()
    }

    func open(_ path: String) { semaphores[path]?.signal() }
    func openAll() { semaphores.values.forEach { $0.signal() } }
}

private func scanner(_ gates: Gates, workers: Int) -> DiskScanner {
    var scanner = DiskScanner(workers: workers, protected: .none)
    scanner.hooks.interval = .milliseconds(20)
    scanner.hooks.stallAfter = .milliseconds(200)
    scanner.hooks.willList = { gates.pass($0) }
    return scanner
}

@Suite(.timeLimit(.minutes(1))) struct StallTests {
    @Test func aBlockedFolderIsNamedSkippedAndItsLateResultIgnored() async throws {
        let fx = try Fixture()
        try fx.file("a/inner/x", size: 100)
        try fx.file("b/inner/x", size: 100)
        let gates = Gates([fx.path("a"), fx.path("b")])
        defer { gates.openAll() }
        let control = ScanControl()
        var waited: [String] = []
        var last: ScanUpdate?
        let updates = scanner(gates, workers: 1).scan(root: URL(fileURLWithPath: fx.root), control: control)
        for try await update in updates {
            last = update
            guard let path = update.waitingOn, path != waited.last else { continue }
            waited.append(path)
            if waited.count == 1 {
                control.skipWaiting()
            } else {
                // The first worker returns while the scan is still open.
                gates.open(waited[0])
                try await Task.sleep(for: .milliseconds(100))
                gates.open(path)
            }
        }
        let final = try #require(last)
        #expect(final.isComplete && final.waitingOn == nil)
        #expect(Set(waited) == [fx.path("a"), fx.path("b")])
        let snap = final.snapshot
        let skipped = try #require(waited.first.map { ($0 as NSString).lastPathComponent })
        let other = skipped == "a" ? "b" : "a"
        #expect(snap.unreadableCount == 1)
        #expect(snap.node(skipped)?.isIncomplete == true)
        #expect(snap.node(skipped + "/inner") == nil)
        #expect(snap.node(other + "/inner") != nil)
        #expect(snap.node(other)?.isIncomplete == false)
        #expect(snap.info(0)?.isIncomplete == true)
        #expect(snap.info(0)?.fileCount == 1)
    }

    @Test func aBlockedRootCanBeSkippedAndSkippingNothingDoesNothing() async throws {
        let fx = try Fixture()
        try fx.file("x")
        let gates = Gates([fx.root])
        defer { gates.openAll() }
        let control = ScanControl()
        control.skipWaiting()
        var last: ScanUpdate?
        for try await update in scanner(gates, workers: 2).scan(
            root: URL(fileURLWithPath: fx.root), control: control) {
            last = update
            control.skipWaiting()
        }
        #expect(last?.isComplete == true)
        #expect(last?.snapshot.unreadableCount == 1)
        control.skipWaiting()
    }

    @Test func endingTheScanDoesNotWaitForABlockedFolder() async throws {
        let fx = try Fixture()
        try fx.folder("a")
        let gates = Gates([fx.path("a")])
        defer { gates.openAll() }
        let stopped = Atomic<Bool>(false)
        var blocked = scanner(gates, workers: 2)
        blocked.hooks.didStop = { stopped.store(true, ordering: .releasing) }
        do {
            for try await update in blocked.scan(root: URL(fileURLWithPath: fx.root))
            where update.waitingOn != nil { break }
        }
        for _ in 0..<500 where !stopped.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(10)) }
        let didStop = stopped.load(ordering: .acquiring)
        #expect(didStop)
    }
}
