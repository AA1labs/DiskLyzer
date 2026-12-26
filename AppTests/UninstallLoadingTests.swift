import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

/// Answers 1000 for every app, but keeps one waiting until released.
private actor HeldSize {
    private var name: String
    private var held: CheckedContinuation<Void, Never>?
    private var watcher: CheckedContinuation<Void, Never>?

    init(holding name: String) { self.name = name }

    func hold(_ next: String) { name = next }

    func size(_ path: String) async -> UInt64? {
        if path.hasSuffix(name) {
            await withCheckedContinuation {
                held = $0
                watcher?.resume()
                watcher = nil
            }
        }
        return 1000
    }

    func reached() async {
        if held == nil { await withCheckedContinuation { watcher = $0 } }
    }

    func release() {
        held?.resume()
        held = nil
    }
}

@Suite @MainActor struct UninstallLoadingTests {
    @Test("Automation settings are offered only when Finder may not be controlled",
          arguments: [(FinderError.notAllowed, true), (FinderError.cancelled, false)])
    func automationSettings(error: FinderError, offered: Bool) async throws {
        let mac = try MadeUpMac()
        defer { mac.remove() }
        try mac.app("Locked", in: "Applications/Managed")
        chmod(mac.path("Applications/Managed"), 0o555)
        let model = mac.model(failing: error)
        model.open()
        await model.ready()
        model.toggle(mac.path("Applications/Managed/Locked.app"))
        await model.ready()
        await model.moveToTrash()
        #expect(model.outcome?.needsAutomation == offered)
        #expect(model.outcome?.lines.first?.reason == error.errorDescription)
    }

    @Test func theCoverStaysUntilTheLastSizeAndDoesNotComeBack() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let held = HeldSize(holding: "Beta.app")
        let model = mac.model(size: { await held.size($0) })
        #expect(model.isPreparing)
        model.open()
        await held.reached()
        while model.measured < 1 { await Task.yield() }
        #expect(model.isPreparing && model.measured == 1)
        #expect(model.reading.title == "Measuring applications" && model.reading.bytes == 1000)
        #expect(model.reading.count == "1 of 2" && model.reading.fraction == 0.5)
        // Leaving and coming back keeps the work going instead of starting over.
        model.open()
        #expect(model.isPreparing && model.measured == 1)
        await held.release()
        await model.ready()
        #expect(!model.isPreparing && model.sizes.count == 2)
        try mac.app("Gamma")
        await held.hold("Gamma.app")
        model.open()
        await held.reached()
        #expect(!model.isPreparing && model.isMeasuring && model.visibleApps.count == 3)
        await held.release()
        await model.ready()
        #expect(model.sizes.count == 3)
    }

    @Test func anUnreadableSizeCountsAsDone() async throws {
        let mac = try twoApps()
        defer { mac.remove() }
        let model = mac.model(size: { _ in nil })
        model.open()
        await model.ready()
        #expect(!model.isPreparing && model.sizes.isEmpty && model.measured == 2)
    }
}
