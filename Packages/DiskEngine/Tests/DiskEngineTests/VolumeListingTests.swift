import Foundation
import Testing
@testable import DiskEngine

private func url(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

private func entry(_ path: String, from: String, local: Bool) -> MountEntry {
    MountEntry(path: path, source: from, isLocal: local, total: 2000, free: 500)
}

@Suite struct VolumeListingTests {
    @Test func aNetworkDiskIsNeverAsked() throws {
        let table = [entry("/", from: "/dev/disk3s3s1", local: true),
                     entry("/Volumes/Share", from: "//me@server/Share", local: false)]
        var asked: [String] = []
        let volumes = VolumeInfo.listing([url("/"), url("/Volumes/Share")], table: table) { volume, _ in
            asked.append(volume.path)
            return VolumeInfo(url: volume, name: "Disk", total: 10, free: 1, freeWithPurgeable: 1)
        }
        #expect(asked == ["/"])
        let share = try #require(volumes.last)
        #expect(share.name == "Share" && share.total == 2000 && share.free == 500)
        #expect(share.traits.isNetwork && !share.traits.canEject)
    }

    @Test func wholeDiskOfADevice() {
        #expect(VolumeTraits.wholeDisk("/dev/disk3s3s1") == "disk3")
        #expect(VolumeTraits.wholeDisk("/dev/disk12") == "disk12")
        #expect(VolumeTraits.wholeDisk("//me@server/Share") == nil)
    }

    @Test func onlyEjectableOrRemovableDisksAwayFromTheStartupOneCanBeEjected() {
        #expect(!VolumeTraits().canEject)
        #expect(VolumeTraits(isEjectable: true).canEject)
        #expect(VolumeTraits(isRemovable: true).canEject)
        #expect(!VolumeTraits(isStartup: true, isEjectable: true).canEject)
        #expect(!VolumeTraits(isOnStartupDevice: true, isRemovable: true).canEject)
    }

    @Test func theStartupDiskIsMarked() throws {
        let startup = try #require(VolumeInfo.mounted().first { $0.url.path == "/" })
        #expect(startup.traits.isStartup && startup.traits.isOnStartupDevice)
        #expect(!startup.traits.canEject && !startup.traits.isNetwork && !startup.traits.isDiskImage)
    }

    @Test func freeingKeepsWhatTheDiskIs() {
        let volume = VolumeInfo(url: url("/"), name: "Disk", total: 10, free: 1, freeWithPurgeable: 1,
                                traits: VolumeTraits(isStartup: true))
        #expect(volume.freeing(2).traits == volume.traits)
    }
}
