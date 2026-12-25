@testable import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// A scan that the test drives by hand, so that nothing on the disk is read.
@MainActor final class FakeScan {
    private(set) var control: ScanControl?
    private(set) var scans = 0
    private var continuation: AsyncThrowingStream<ScanUpdate, Error>.Continuation?

    func model() -> AppModel {
        let (stream, continuation) = AsyncThrowingStream<ScanUpdate, Error>.makeStream()
        self.continuation = continuation
        return AppModel(defaults: freshDefaults(), scanFolder: { _, control in
            MainActor.assumeIsolated {
                self.control = control
                self.scans += 1
            }
            return stream
        })
    }

    func send(_ snapshot: DiskSnapshot, complete: Bool = false, waitingOn: String? = nil, folder: String? = nil,
              finished: Set<NodeID> = []) {
        continuation?.yield(ScanUpdate(
            snapshot: snapshot, isComplete: complete, waitingOn: waitingOn, currentFolder: folder,
            finishedFolders: finished))
        if complete { continuation?.finish() }
    }

    func fail() { continuation?.finish(throwing: ScanError.unreadableRoot("/x")) }
}

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "disklyzer-tests-\(UUID().uuidString)")!
}

func read(_ fixture: Fixture) async throws -> DiskSnapshot {
    var last: DiskSnapshot?
    for try await update in DiskScanner().scan(root: fixture.root) { last = update.snapshot }
    return try #require(last)
}

@MainActor func until(_ condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition())
}

@Suite @MainActor struct ScanScreenTests {
    @Test func scanningStaysOnTheStartScreenWithLiveFigures() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let snapshot = try await read(fixture)
        let fake = FakeScan()
        let model = fake.model()
        model.scan(fixture.root)
        #expect(model.screen == .start && model.scanning?.url == fixture.root && model.scanRow == nil)
        fake.send(snapshot, folder: "/a/b")
        try await until { model.scanning?.folder == "/a/b" }
        let root = try #require(snapshot.info(0))
        #expect(model.scanning?.bytes == root.bytes)
        #expect(model.scanning?.items == root.fileCount + root.folderCount)
        #expect(model.screen == .start && model.snapshot == nil && !model.isComplete)
        // An update between two folders keeps the last one shown.
        fake.send(snapshot, waitingOn: "/slow")
        try await until { model.waitingOn == "/slow" }
        #expect(model.scanning?.folder == "/a/b")
    }

    @Test func aDiskIsShownInItsOwnRow() throws {
        let model = FakeScan().model()
        let disk = try #require(model.volumes.first { $0.url.path == "/" })
        model.scan(disk.url)
        #expect(model.scanRow == disk.url)
    }

    @Test func waitingThenFinishingShowsTheChart() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let snapshot = try await read(fixture)
        let fake = FakeScan()
        let model = fake.model()
        model.scan(fixture.root)
        fake.send(snapshot, waitingOn: "/slow")
        try await until { model.waitingOn == "/slow" }
        #expect(model.screen == .start && model.scanning != nil)
        model.skipWaiting()
        fake.send(snapshot, complete: true)
        await model.scanTask?.value
        await model.layoutTask?.value
        #expect(model.screen == .browser && model.scanning == nil && model.waitingOn == nil)
        #expect(model.isComplete && model.map.isComplete)
    }

    @Test func cancellingStaysOnTheStartScreen() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let snapshot = try await read(fixture)
        let fake = FakeScan()
        let model = fake.model()
        model.scan(fixture.root)
        fake.send(snapshot, waitingOn: "/slow")
        try await until { model.waitingOn != nil }
        let task = model.scanTask
        model.cancelScan()
        fake.send(snapshot, complete: true)
        await task?.value
        #expect(model.screen == .start && model.scanning == nil && model.waitingOn == nil)
        #expect(model.snapshot == nil && model.scanError == nil)
    }

    @Test func failureStaysOnTheStartScreenWithItsMessage() async throws {
        let fake = FakeScan()
        let model = fake.model()
        model.scan(URL(fileURLWithPath: "/x"))
        fake.fail()
        await model.scanTask?.value
        #expect(model.screen == .start && model.scanning == nil && model.scanError != nil)
    }

    @Test func aFinishedScanOpensAgainWithoutScanning() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let snapshot = try await read(fixture)
        let fake = FakeScan()
        let model = fake.model()
        #expect(model.finishedScan == nil)
        model.showResults()
        #expect(model.screen == .start)
        model.scan(fixture.root)
        #expect(model.finishedScan == nil)
        fake.send(snapshot, complete: true)
        await model.scanTask?.value
        let folder = try #require(model.snapshot?.children(of: 0).first { $0.kind == .folder }?.id)
        model.enter(folder)
        model.showStart()
        #expect(model.screen == .start && model.finishedScan == fixture.root && model.scannedAt != nil)
        #expect(model.finishedRow == nil)
        model.showResults()
        #expect(model.screen == .browser && model.scanning == nil)
        #expect(model.navigation.current == folder)
    }

    @Test func rescanUsesTheStartScreen() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = AppModel(defaults: freshDefaults())
        model.scan(fixture.root)
        await model.scanTask?.value
        #expect(model.screen == .browser)
        model.rescan()
        #expect(model.screen == .start && model.scanning != nil && model.snapshot == nil)
        // We are already on the start screen, so the scan goes on.
        model.showStart()
        #expect(model.scanning != nil)
        await model.scanTask?.value
        #expect(model.screen == .browser && model.scanning == nil)
        model.rescan()
        model.cancelScan()
        #expect(model.screen == .start && model.snapshot == nil)
    }
}

@Suite @MainActor struct ReviewListTests {
    @Test func clearEmptiesTheReviewList() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = AppModel(defaults: freshDefaults())
        model.scan(fixture.root)
        await model.scanTask?.value
        let media = try #require(model.snapshot?.children(of: 0).first { $0.name == "media" }?.id)
        model.collect(media)
        #expect(model.collector.contains(media))
        model.collector.openReview()
        model.collector.clear()
        #expect(model.collector.contains(media))
        model.collector.close()
        model.collector.clear()
        #expect(!model.collector.contains(media) && model.collector.collection.items.isEmpty)
    }
}
