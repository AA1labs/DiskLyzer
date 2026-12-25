import Foundation
import Synchronization
import Testing
@testable import DiskEngine

/// Records every listing and holds the first one below the root until the test lets it go.
private final class Order: Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let listed = Mutex<[String]>([])
    private let held = Mutex(false)
    private let root: String

    init(root: String) { self.root = root }

    var paths: [String] { listed.withLock { $0 } }

    func pass(_ path: String) {
        listed.withLock { $0.append(String(path.dropFirst(root.count + 1))) }
        guard path != root, held.withLock({ first in defer { first = true }; return !first }) else { return }
        gate.wait()
    }

    func release() { gate.signal() }
}

private func scanner(workers: Int, hooks: (inout ScanHooks) -> Void = { _ in }) -> DiskScanner {
    var scanner = DiskScanner(workers: workers, protected: .none)
    scanner.hooks.interval = .milliseconds(10)
    hooks(&scanner.hooks)
    return scanner
}

private func tree() throws -> Fixture {
    let fx = try Fixture()
    for top in ["a", "b", "c"] {
        for sub in ["one", "two"] {
            try fx.file("\(top)/\(sub)/deep/x.bin", size: 1_100_000)
            try fx.file("\(top)/\(sub)/small", size: 5000)
        }
    }
    let linked = try fx.file("a/one/linked.bin", size: 2_000_000)
    try FileManager.default.linkItem(atPath: linked, toPath: fx.path("a/two/linked.bin"))
    try fx.file("top.bin", size: 1_200_000)
    return fx
}

/// Every node by its path, with its figures.
private func figures(_ snapshot: DiskSnapshot, _ id: NodeID = 0) -> [String: [UInt64]] {
    var result: [String: [UInt64]] = [:]
    let info = snapshot.info(id)!
    let path = snapshot.path(of: id)!
    // Which of two hard-linked names holds the bytes depends on the order, as it always has.
    if !path.hasSuffix("linked.bin") && !path.hasSuffix("/a/one") && !path.hasSuffix("/a/two") {
        result[path] = [info.bytes, UInt64(info.fileCount), UInt64(info.folderCount)]
    }
    for child in snapshot.children(of: id) { result.merge(figures(snapshot, child.id)) { a, _ in a } }
    return result
}

@Suite(.timeLimit(.minutes(1))) struct LiveScanTests {
    @Test func idsStayTheSameFromTheFirstUpdateToTheLast() async throws {
        let fx = try tree()
        let slow = scanner(workers: 1) { $0.willList = { _ in Thread.sleep(forTimeInterval: 0.03) } }
        var updates: [ScanUpdate] = []
        for try await update in slow.scan(root: URL(fileURLWithPath: fx.root)) { updates.append(update) }
        let final = try #require(updates.last).snapshot
        #expect(updates.count > 2)
        for update in updates {
            for id in 0..<NodeID(update.snapshot.nodes.count) {
                #expect(update.snapshot.path(of: id) == final.path(of: id))
            }
        }
    }

    @Test func theRootIsSentAsSoonAsItIsListed() async throws {
        let fx = try tree()
        let order = Order(root: fx.root)
        defer { order.release() }
        let held = scanner(workers: 1) {
            $0.interval = .seconds(3600)
            $0.willList = { order.pass($0) }
        }
        for try await update in held.scan(root: URL(fileURLWithPath: fx.root)) {
            #expect(!update.isComplete)
            #expect(Set(update.snapshot.children(of: 0).map(\.name)) == ["a", "b", "c", "top.bin"])
            #expect(update.finishedFolders.isEmpty)
            break
        }
    }

    @Test func finishedFoldersHaveNothingLeftToRead() async throws {
        let fx = try tree()
        let slow = scanner(workers: 1) { $0.willList = { _ in Thread.sleep(forTimeInterval: 0.03) } }
        var updates: [ScanUpdate] = []
        for try await update in slow.scan(root: URL(fileURLWithPath: fx.root)) { updates.append(update) }
        let final = try #require(updates.last)
        let folders = final.snapshot.children(of: 0).filter { $0.kind == .folder }
        #expect(final.finishedFolders == Set(folders.map(\.id)))
        #expect(updates.contains { !$0.isComplete && !$0.finishedFolders.isEmpty })
        for update in updates {
            for id in update.finishedFolders {
                #expect(update.snapshot.info(id)?.bytes == final.snapshot.info(id)?.bytes)
                #expect(update.snapshot.info(id)?.folderCount == 4)
            }
        }
    }

    @Test func aSkippedFolderCountsAsFinished() async throws {
        let fx = try Fixture()
        try fx.file("a/inner/x", size: 100)
        try fx.file("b/inner/x", size: 100)
        let order = Order(root: fx.root)
        defer { order.release() }
        let stuck = scanner(workers: 1) {
            $0.stallAfter = .milliseconds(100)
            $0.willList = { order.pass($0) }
        }
        let control = ScanControl()
        var last: ScanUpdate?
        for try await update in stuck.scan(root: URL(fileURLWithPath: fx.root), control: control) {
            last = update
            if update.waitingOn != nil { control.skipWaiting() }
        }
        let final = try #require(last)
        #expect(final.isComplete && final.snapshot.unreadableCount == 1)
        #expect(final.finishedFolders == Set(final.snapshot.children(of: 0).map(\.id)))
    }

    @Test func aPrioritisedFolderIsReadBeforeTheRest() async throws {
        let fx = try tree()
        let order = Order(root: fx.root)
        let held = scanner(workers: 1) { $0.willList = { order.pass($0) } }
        let control = ScanControl()
        var wanted: String?
        for try await update in held.scan(root: URL(fileURLWithPath: fx.root), control: control) {
            // The root, and one folder that is being held.
            guard wanted == nil, order.paths.count == 2 else { continue }
            let busy = order.paths[1]
            let folder = try #require(update.snapshot.children(of: 0).first { $0.kind == .folder && $0.name != busy })
            wanted = folder.name
            control.prioritize(folder.id)
            order.release()
        }
        let name = try #require(wanted)
        // What was being read finishes its listing, then all of the wanted folder comes.
        let next = order.paths.dropFirst(2).prefix(5)
        #expect(next.count == 5 && next.allSatisfy { $0 == name || $0.hasPrefix(name + "/") })
        #expect(order.paths.count == 1 + 3 * 5)
    }

    @Test func totalsDoNotDependOnTheOrder() async throws {
        let fx = try tree()
        let plain = try await fx.scan()
        let slow = scanner(workers: 1) { $0.willList = { _ in Thread.sleep(forTimeInterval: 0.02) } }
        let control = ScanControl()
        control.prioritize(9999)
        var last: ScanUpdate?
        var turn = 0
        for try await update in slow.scan(root: URL(fileURLWithPath: fx.root), control: control) {
            last = update
            let folders = update.snapshot.children(of: 0).filter { $0.kind == .folder }.map(\.id)
            turn += 1
            control.prioritize(turn % 4 == 3 || folders.isEmpty ? nil : folders[turn % folders.count])
        }
        let shuffled = try #require(last).snapshot
        #expect(shuffled.info(0)?.bytes == plain.info(0)?.bytes)
        #expect(shuffled.info(0)?.fileCount == plain.info(0)?.fileCount)
        #expect(shuffled.info(0)?.folderCount == plain.info(0)?.folderCount)
        #expect(figures(shuffled) == figures(plain))
        control.prioritize(1)
    }
}
