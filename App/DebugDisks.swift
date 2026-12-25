#if DEBUG
import DiskEngine
import Foundation

/// The start screen over made-up disks: `disks`, `disks-low`, `disks-ejecting`, and `disks-scanned` or `disks-folder` after `--scan`.
@MainActor enum DebugDisks {
    static func show(_ state: String, in model: AppModel) {
        let free: UInt64 = state == "disks-low" ? 31_000_000_000 : 84_400_000_000
        var disks = [
            disk("/", "Macintosh HD", 494_400_000_000, free,
                 VolumeTraits(isStartup: true, isOnStartupDevice: true, isEncrypted: true, isInternal: true)),
            disk("/Volumes/Sample Image", "Sample Image", 5_500_000, 3_100_000,
                 VolumeTraits(isDiskImage: true, isEjectable: true)),
            disk("/Volumes/Backup", "Backup", 1_000_000_000_000, 62_000_000_000,
                 VolumeTraits(isInternal: false, isEjectable: true)),
            disk("/Volumes/Share", "Share", 2_000_000_000_000, 900_000_000_000, VolumeTraits(isNetwork: true)),
        ]
        // The scanned folder stands in for a disk, so that its row offers the scan.
        if state == "disks-scanned", let root = model.rootURL?.resolvingSymlinksInPath() {
            disks[1] = disk(root.path, "Sample Image", 5_500_000, 3_100_000, disks[1].traits)
        }
        model.volumeSource = { disks }
        model.refreshVolumes()
        model.showStart()
        // Made up, so that nothing real is ever ejected from these rows.
        model.disks.unmount = { _ in try await Task.sleep(for: .seconds(600)) }
        if state == "disks-ejecting" {
            let image = disks[1]
            Task { await model.eject(image) }
        }
    }

    private static func disk(_ path: String, _ name: String, _ total: UInt64, _ free: UInt64,
                             _ traits: VolumeTraits) -> VolumeInfo {
        VolumeInfo(url: URL(fileURLWithPath: path, isDirectory: true), name: name, total: total, free: free,
                   freeWithPurgeable: free, traits: traits)
    }
}
#endif
