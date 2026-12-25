import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private let tops = ["big", "medium", "small", "tiny"]

/// Top folders of very different size, each with a file of its own.
private func uneven() throws -> Fixture {
    let fx = try Fixture()
    for (top, subfolders) in zip(tops, [12, 6, 3, 2]) {
        try fx.file("\(top)/own.bin", size: 1_100_000)
        for index in 0..<subfolders { try fx.file("\(top)/s\(index)/deep/x", size: 5000) }
    }
    return fx
}

private func scanner(workers: Int, willList: @escaping @Sendable (String) -> Void) -> DiskScanner {
    var scanner = DiskScanner(workers: workers, protected: .none)
    scanner.hooks.interval = .milliseconds(5)
    scanner.hooks.willList = willList
    return scanner
}

private struct Totals: Equatable {
    var bytes: UInt64 = 0
    var files = 0
    var folders = 0
}

/// What `lstat` says is below `path`, with every file that has several names counted once.
private func walk(_ path: String, counted: inout Set<UInt64>) throws -> Totals {
    var totals = Totals()
    for name in try FileManager.default.contentsOfDirectory(atPath: path) {
        let child = path + "/" + name
        var info = stat()
        try #require(lstat(child, &info) == 0)
        if info.st_mode & S_IFMT == S_IFDIR {
            let below = try walk(child, counted: &counted)
            totals.bytes += below.bytes
            totals.files += below.files
            totals.folders += below.folders + 1
        } else {
            totals.files += 1
            if counted.insert(info.st_ino).inserted { totals.bytes += UInt64(info.st_blocks) * 512 }
        }
    }
    return totals
}

private func totals(_ info: NodeInfo?) -> Totals {
    Totals(bytes: info?.bytes ?? 0, files: info?.fileCount ?? 0, folders: info?.folderCount ?? 0)
}

@Suite(.timeLimit(.minutes(1))) struct FairScanTests {
    @Test func everyTopFolderStartsBeforeAnyIsReadFurther() async throws {
        let fx = try uneven()
        let listed = Mutex<[String]>([])
        let root = fx.root
        let scan = scanner(workers: 1) { path in
            listed.withLock { $0.append(String(path.dropFirst(root.count + 1))) }
        }
        _ = try await lastSnapshot(scan, fx.root)
        let first = listed.withLock { Array($0.dropFirst().prefix(tops.count)) }
        #expect(Set(first) == Set(tops))
    }

    @Test func everyTopFolderHasASizeBeforeTheLargestFinishes() async throws {
        let fx = try uneven()
        let slow = scanner(workers: 1) { _ in Thread.sleep(forTimeInterval: 0.02) }
        var early = false
        for try await update in slow.scan(root: URL(fileURLWithPath: fx.root)) {
            let folders = update.snapshot.children(of: 0)
            let largest = folders.first { $0.name == "big" }?.id
            guard let largest, !update.finishedFolders.contains(largest) else { continue }
            early = early || folders.count == tops.count && folders.allSatisfy { $0.bytes > 0 }
        }
        #expect(early)
    }

    @Test func aBlockedFolderDoesNotStopTheOthers() async throws {
        let fx = try uneven()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let blocked = fx.path("big")
        let scan = scanner(workers: 2) { path in
            if path == blocked { gate.wait() }
        }
        var released = false
        var last: ScanUpdate?
        for try await update in scan.scan(root: URL(fileURLWithPath: fx.root)) {
            last = update
            guard !released, update.finishedFolders.count == tops.count - 1 else { continue }
            released = true
            gate.signal()
        }
        #expect(released && last?.isComplete == true)
        #expect(last?.finishedFolders.count == tops.count)
    }

    @Test func totalsMatchAWalkOfTheDisk() async throws {
        let fx = try uneven()
        let linked = try fx.file("big/s0/linked.bin", size: 2_000_000)
        try FileManager.default.linkItem(atPath: linked, toPath: fx.path("small/s1/linked.bin"))
        let snapshot = try await fx.scan()
        var counted: Set<UInt64> = []
        #expect(totals(snapshot.info(0)) == (try walk(fx.root, counted: &counted)))
        for top in ["medium", "tiny"] {
            var own: Set<UInt64> = []
            #expect(totals(snapshot.node(top)) == (try walk(fx.path(top), counted: &own)))
        }
    }

    @Test func endingTheScanStopsTheReading() async throws {
        let fx = try uneven()
        let listed = Atomic<Int>(0)
        let stopped = Atomic<Bool>(false)
        var scan = scanner(workers: 1) { _ in
            listed.add(1, ordering: .relaxed)
            Thread.sleep(forTimeInterval: 0.02)
        }
        scan.hooks.didStop = { stopped.store(true, ordering: .releasing) }
        do {
            for try await _ in scan.scan(root: URL(fileURLWithPath: fx.root)) { break }
        }
        for _ in 0..<500 where !stopped.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        let count = listed.load(ordering: .relaxed)
        try await Task.sleep(for: .milliseconds(200))
        #expect(stopped.load(ordering: .acquiring) && listed.load(ordering: .relaxed) == count)
        // The whole tree has 51 folders to list.
        #expect(count < 51)
    }
}

@Suite struct WorkQueueTests {
    private func job(_ id: NodeID, top: NodeID) -> WorkQueue.Job { .init(id: id, top: top, path: []) }

    private func drain(_ queue: inout WorkQueue) -> [NodeID] {
        var ids: [NodeID] = []
        while let job = queue.pop() { ids.append(job.id) }
        return ids
    }

    @Test func theTopFoldersAreServedInTurnAndDepthFirstWithin() {
        var queue = WorkQueue(turn: 1)
        queue.push([job(1, top: 1), job(2, top: 2)])
        #expect(queue.pop()?.id == 1)
        queue.push([job(10, top: 1), job(11, top: 1)])
        #expect(queue.pop()?.id == 2)
        queue.push([job(20, top: 2)])
        #expect(drain(&queue) == [11, 20, 10])
        #expect(queue.isEmpty)
    }

    @Test func aTurnLastsSeveralFoldersAfterTheFirst() {
        var queue = WorkQueue(turn: 2)
        queue.push([job(1, top: 1), job(2, top: 2)])
        #expect([queue.pop()?.id, queue.pop()?.id] == [1, 2])
        queue.push([job(10, top: 1), job(11, top: 1), job(12, top: 1)])
        queue.push([job(20, top: 2), job(21, top: 2), job(22, top: 2)])
        #expect(drain(&queue) == [12, 11, 22, 21, 10, 20])
    }

    @Test func thePrioritisedFoldersComeFirstAndTheRestFollow() {
        var queue = WorkQueue()
        queue.push([job(1, top: 1), job(2, top: 2), job(3, top: 3), job(21, top: 2)])
        queue.prioritize(2) { $0 == 2 || $0 == 21 }
        #expect(queue.pop()?.id == 21)
        queue.push([job(22, top: 2)], urgent: true)
        #expect(drain(&queue) == [22, 2, 1, 3])
        queue.push([job(4, top: 1), job(5, top: 2)])
        queue.prioritize(2) { $0 == 5 }
        queue.prioritize(nil) { _ in false }
        #expect(Set(drain(&queue)) == [4, 5])
    }
}
