import AppKit
import Combine
import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

private func disk(_ url: URL, _ name: String, traits: VolumeTraits) -> VolumeInfo {
    VolumeInfo(url: url, name: name, total: 1000, free: 500, freeWithPurgeable: 500, traits: traits)
}

/// What the made-up Mac has mounted, and what was asked to be ejected.
@MainActor private final class Mounted {
    var volumes: [VolumeInfo]
    var ejected: [URL] = []
    init(_ volumes: [VolumeInfo]) { self.volumes = volumes }
}

private let stick = VolumeTraits(isEjectable: true, device: "stick")

@MainActor private func made(_ mounted: Mounted, failing: Error? = nil) -> AppModel {
    let defaults = UserDefaults(suiteName: "disklyzer-disks-\(UUID().uuidString)")!
    let model = AppModel(defaults: defaults)
    model.volumeSource = { mounted.volumes }
    model.refreshVolumes()
    model.disks.unmount = { url in
        if let failing { throw failing }
        await MainActor.run {
            mounted.ejected.append(url)
            mounted.volumes.removeAll { $0.url == url }
        }
    }
    return model
}

@MainActor private func scan(_ model: AppModel, _ url: URL) async {
    model.scan(url)
    await model.scanTask?.value
    await model.layoutTask?.value
}

@Suite struct DiskWordingTests {
    @Test func saysSizeAndKind() {
        let us = Locale(identifier: "en_US")
        func say(_ total: UInt64, _ traits: VolumeTraits) -> String {
            DiskWording.description(total: total, traits: traits, locale: us)
        }
        #expect(say(494_400_000_000, VolumeTraits(isStartup: true, isEncrypted: true, isInternal: true))
            == "494.4 GB encrypted startup disk")
        #expect(say(5_500_000, VolumeTraits(isDiskImage: true)) == "5.5 MB disk image")
        #expect(say(1_000_000_000_000, VolumeTraits(isInternal: false)) == "1 TB external disk")
        #expect(say(0, VolumeTraits(isNetwork: true)) == "network disk")
        #expect(say(2_000, VolumeTraits(isInternal: true)) == "2 KB internal disk")
        #expect(say(2_000, VolumeTraits(isRemovable: true)) == "2 KB removable disk")
        // Nothing is said that macOS did not report.
        #expect(say(2_000, VolumeTraits()) == "2 KB disk")
    }

    @Test func namesTheDisksThatLeaveWithIt() {
        #expect(DiskWording.ejectHelp(name: "A", others: []) == "Eject A")
        #expect(DiskWording.ejectHelp(name: "A", others: ["B", "C"])
            == "Also ejects B and C, on the same device")
    }
}

@Suite @MainActor struct DiskEjectTests {
    @Test func ejectingClosesTheScanOfThatDisk() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = fixture.root.resolvingSymlinksInPath()
        let volume = disk(root, "Stick", traits: stick)
        let mounted = Mounted([volume])
        let model = made(mounted)
        await scan(model, root.appendingPathComponent("project"))
        model.screen = .browser
        await model.eject(volume)
        #expect(mounted.ejected == [volume.url] && model.volumes.isEmpty)
        #expect(model.finishedScan == nil && model.snapshot == nil && model.screen == .start)
        #expect(model.disks.failure == nil && model.disks.ejecting == nil)
    }

    @Test func ejectingAnotherDiskKeepsTheScan() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let volume = disk(URL(fileURLWithPath: "/Volumes/made-up"), "Stick", traits: stick)
        let model = made(Mounted([volume]))
        await scan(model, fixture.root)
        await model.eject(volume)
        #expect(model.finishedScan != nil)
    }

    @Test func aFailureIsSaidAndNothingCloses() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = fixture.root.resolvingSymlinksInPath()
        let volume = disk(root, "Stick", traits: stick)
        let model = made(Mounted([volume]), failing: CocoaError(.fileWriteUnknown))
        await scan(model, root)
        await model.eject(volume)
        #expect(model.disks.failure?.name == "Stick" && model.disks.failure?.message.isEmpty == false)
        #expect(model.finishedScan != nil && model.disks.ejecting == nil)
    }

    @Test func theStartupDiskIsNeverEjected() async {
        let startup = disk(URL(fileURLWithPath: "/"), "Mac", traits: VolumeTraits(isStartup: true, isEjectable: true))
        let mounted = Mounted([startup])
        let model = made(mounted)
        #expect(!model.canEject(startup))
        await model.eject(startup)
        #expect(mounted.ejected.isEmpty)
    }

    @Test func notWhileAScanRuns() async {
        let volume = disk(URL(fileURLWithPath: "/Volumes/made-up"), "Stick", traits: stick)
        let mounted = Mounted([volume])
        let model = made(mounted)
        #expect(model.canEject(volume))
        model.showSampleScan(waiting: false)
        #expect(!model.canEject(volume))
        await model.eject(volume)
        #expect(mounted.ejected.isEmpty)
    }

    @Test func disksOnTheSameDeviceAreNamed() {
        let one = disk(URL(fileURLWithPath: "/Volumes/a"), "A", traits: stick)
        let two = disk(URL(fileURLWithPath: "/Volumes/b"), "B", traits: stick)
        let other = disk(URL(fileURLWithPath: "/Volumes/c"), "C", traits: VolumeTraits(isEjectable: true))
        let model = made(Mounted([one, two, other]))
        #expect(model.sharing(one) == ["B"] && model.sharing(other).isEmpty)
    }
}

@Suite @MainActor struct DiskMenuTests {
    @Test func forgetIsOnlyForTheScannedPlace() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = fixture.root.resolvingSymlinksInPath()
        let volume = disk(root, "Stick", traits: stick)
        let model = made(Mounted([volume]))
        #expect(!model.canForget(volume.url))
        await scan(model, root)
        #expect(model.canForget(volume.url) && !model.canForget(URL(fileURLWithPath: "/Volumes/other")))
        model.forgetLastScan()
        #expect(model.finishedScan == nil)
    }

    @Test func mountingUnmountingAndRenamingAreNoticed() async throws {
        var count = 0
        let watching = SystemActions.volumeChanges.sink { count += 1 }
        defer { watching.cancel() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.post(name: name, object: nil)
        }
        // Delivered on a later turn of the main loop.
        for _ in 0..<100 where count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(count == 3)
    }
}
