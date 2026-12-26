import CoreServices
import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private final class FakeEvents: EventSource {
    let handler = Mutex<(@Sendable ([FileEvent]) -> Void)?>(nil)
    let stopped = Mutex(false)

    func start(root: String, since: UInt64, handler: @escaping @Sendable ([FileEvent]) -> Void) -> Bool {
        self.handler.withLock { $0 = handler }
        return true
    }
    func flush() {}
    func stop() { stopped.withLock { $0 = true } }

    func send(_ path: String, _ flags: Int = 0) {
        let handler = handler.withLock { $0 }
        handler?([FileEvent(path: Array(path.utf8), flags: UInt32(flags))])
    }
    func caughtUp() { send("/", kFSEventStreamEventFlagHistoryDone) }
}

@Suite struct ChangeWatcherTests {
    @Test func gathersFoldersAndSubtrees() async throws {
        let events = FakeEvents()
        let watcher = ChangeWatcher(root: "/r", since: 1, source: events)
        #expect(watcher.state == .catchingUp)
        #expect(await watcher.changes() == nil)
        events.send("/r/a/")
        events.send("/r/b/", kFSEventStreamEventFlagMustScanSubDirs)
        events.send("/r/c/volume/", kFSEventStreamEventFlagMount)
        events.caughtUp()
        #expect(watcher.state == .ready)
        let before = ChangeWatcher.currentEventID()
        let changes = try #require(await watcher.changes())
        let through = try #require(changes.through)
        #expect(changes == ScanChanges(folders: ["/r/a", "/r/c"], subtrees: ["/r/b"], through: through))
        #expect(through >= before && through <= ChangeWatcher.currentEventID())
    }

    @Test(arguments: [kFSEventStreamEventFlagUserDropped, kFSEventStreamEventFlagKernelDropped,
                      kFSEventStreamEventFlagEventIdsWrapped, kFSEventStreamEventFlagRootChanged])
    func cannotBeTrusted(flag: Int) async {
        let events = FakeEvents()
        let watcher = ChangeWatcher(root: "/r", since: 1, source: events)
        events.caughtUp()
        events.send("/r/a/", flag)
        #expect(watcher.state == .unusable)
        #expect(await watcher.changes() == nil)
    }

    @Test func givesUpOnTooManyFoldersOrASlowReplay() async {
        let events = FakeEvents()
        let watcher = ChangeWatcher(root: "/r", since: 1, source: events, folderLimit: 2)
        events.caughtUp()
        for name in ["a", "b", "c"] { events.send("/r/\(name)/") }
        #expect(watcher.state == .unusable)
        let slow = ChangeWatcher(root: "/r", since: 1, source: FakeEvents(), replayLimit: .zero)
        #expect(slow.state == .unusable)
    }

    @Test func stopsItsSourceWhenDropped() {
        let events = FakeEvents()
        var watcher: ChangeWatcher? = ChangeWatcher(root: "/r", since: 1, source: events)
        #expect(watcher != nil)
        watcher = nil
        #expect(events.stopped.withLock { $0 })
    }

    @Test func realEventsLeadToAnEqualRescan() async throws {
        let fx = try Fixture()
        try fx.file("a/b/data", size: 2_000_000)
        try fx.file("c/d/data", size: 10)
        try await Task.sleep(for: .seconds(1))
        let watcher = ChangeWatcher(root: fx.root, since: ChangeWatcher.currentEventID())
        let old = try await fx.scan()
        try fx.file("a/b/more", size: 1_500_000)
        try FileManager.default.moveItem(atPath: fx.path("c/d"), toPath: fx.path("c/e"))
        try fx.file("c/e/data2", size: 4000)
        #expect(link(fx.path("a/b/data"), fx.path("c/link")) == 0)
        for _ in 0..<300 where watcher.state != .ready { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .seconds(3))
        let changes = try #require(await watcher.changes())
        let result = try await rescan(old, changes)
        #expect(result.isFastRescan)
        try await expectEqualsFull(result, fx, "\(changes)")
    }
}
