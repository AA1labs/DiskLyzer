import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

private func disk(_ path: String, device: String) -> VolumeInfo {
    VolumeInfo(url: URL(fileURLWithPath: path, isDirectory: true), name: (path as NSString).lastPathComponent,
               total: 1000, free: 500, freeWithPurgeable: 500,
               traits: VolumeTraits(isEjectable: true, device: device))
}

private let one = disk("/Volumes/made-up-one", device: "a")
private let two = disk("/Volumes/made-up-two", device: "a")
private let other = disk("/Volumes/made-up-other", device: "b")

/// A made-up Mac whose unmount waits until the test says how it ended.
@MainActor private final class Held {
    var volumes = [one, two, other]
    private(set) var said: [String] = []
    private var finish: CheckedContinuation<Void, Error>?
    let model = AppModel(defaults: UserDefaults(suiteName: "disklyzer-eject-\(UUID().uuidString)")!)

    init() {
        model.volumeSource = { [unowned self] in volumes }
        model.refreshVolumes()
        model.disks.announce = { [unowned self] in said.append($0) }
        model.disks.unmount = { [unowned self] _ in try await wait() }
    }

    private func wait() async throws {
        try await withCheckedThrowingContinuation { finish = $0 }
    }

    func start() async -> Task<Void, Never> {
        let task = Task { await model.eject(one) }
        while finish == nil { await Task.yield() }
        return task
    }

    func end(_ task: Task<Void, Never>, failing: Error? = nil) async {
        if let failing { finish?.resume(throwing: failing) } else { finish?.resume() }
        finish = nil
        await task.value
    }

    var names: [String] { model.volumes.map(\.name) }
}

@Suite @MainActor struct EjectProgressTests {
    @Test func theRowsThatLeaveSaySoAtOnce() async {
        let held = Held()
        let task = await held.start()
        #expect(held.model.disks.isLeaving(one.url) && held.model.disks.isLeaving(two.url))
        #expect(!held.model.disks.isLeaving(other.url))
        #expect(held.model.disks.isLeaving(one.url.appendingPathComponent("folder")))
        #expect(!held.model.canEject(other))
        #expect(held.said == ["Ejecting made-up-one and made-up-two"])
        await held.end(task)
        #expect(!held.model.disks.isLeaving(one.url))
    }

    @Test func aStaleListDoesNotKeepThemAfterSuccess() async {
        let held = Held()
        let task = await held.start()
        // macOS still lists all three.
        await held.end(task)
        #expect(held.names == ["made-up-other"])
        #expect(held.said.last == "Ejected made-up-one and made-up-two")
    }

    @Test func aLaterMountShowsAgain() async {
        let held = Held()
        let task = await held.start()
        await held.end(task)
        held.model.refreshVolumes()
        #expect(held.names == ["made-up-one", "made-up-two", "made-up-other"])
    }

    @Test func aRowThatLeftEarlyStaysAwayWhileEjecting() async {
        let held = Held()
        let task = await held.start()
        held.volumes = [two, other]
        held.model.refreshVolumes()
        #expect(held.names == ["made-up-two", "made-up-other"])
        held.volumes = [one, two, other]
        held.model.refreshVolumes()
        #expect(held.names == ["made-up-two", "made-up-other"])
        #expect(held.model.disks.hasDeparted(one.url))
        await held.end(task)
        #expect(held.names == ["made-up-other"])
    }

    @Test func failureRestoresTheRows() async {
        let held = Held()
        let task = await held.start()
        held.volumes = [two, other]
        held.model.refreshVolumes()
        held.volumes = [one, two, other]
        await held.end(task, failing: CocoaError(.fileWriteUnknown))
        #expect(held.names == ["made-up-one", "made-up-two", "made-up-other"])
        #expect(!held.model.disks.isLeaving(one.url) && held.model.disks.ejecting == nil)
        #expect(held.model.disks.failure?.name == "made-up-one")
    }
}
