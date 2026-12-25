import DiskEngine
import Foundation

/// Values read from the model for the screens.
extension AppModel {
    var space: VolumeSpace? {
        guard isComplete, let volume, let total = snapshot?.info(0)?.bytes else { return nil }
        return VolumeSpace(volume: volume, scanned: total)
    }

    var breadcrumb: [NodeInfo] {
        guard let snapshot else { return [] }
        return snapshot.ancestors(of: navigation.current).compactMap { snapshot.info($0) }
    }

    var target: NodeID { askTarget ?? navigation.current }

    func title(of info: NodeInfo) -> String {
        guard info.id == 0 else { return info.name }
        return volume?.name ?? (info.name.isEmpty ? "/" : info.name)
    }

    /// The disk whose row shows the scan. Nil when a folder is being scanned.
    var scanRow: URL? { scanning.flatMap { disk(at: $0.url) } }

    /// The finished scan that the start screen can open again.
    var finishedScan: URL? { isComplete && scanning == nil ? rootURL : nil }

    /// The disk whose row offers the finished scan. Nil when a folder was scanned.
    var finishedRow: URL? { finishedScan.flatMap(disk) }

    private func disk(at url: URL) -> URL? {
        let path = url.resolvingSymlinksInPath().path
        return volumes.first { $0.url.path == path }?.url
    }

    var startupDisk: VolumeInfo? { volumes.first { $0.url.path == "/" } }

    /// The home folder's disk has under a tenth free.
    var isLowOnSpace: Bool {
        startupDisk.map { Self.isLowOnSpace(free: $0.free, total: $0.total) } ?? false
    }

    static func isLowOnSpace(free: UInt64, total: UInt64) -> Bool { free < total / 10 }

    /// Quick Clean deleted something on the scanned disk after the scan.
    var isScanOutOfDate: Bool {
        let deleted = [quick.removedAt, trash.removedAt].compactMap { $0 }.max()
        guard isComplete, let rootURL, let scannedAt, let removed = deleted, removed > scannedAt
        else { return false }
        var scanned = stat(), cleaned = stat()
        return stat(rootURL.path, &scanned) == 0 && stat(quick.home, &cleaned) == 0 && scanned.st_dev == cleaned.st_dev
    }

    // MARK: Quitting

    /// Work that a relaunch for an update must not cut short.
    var isBusyForUpdate: Bool { scanning != nil || isMovingItems || trash.isEmptying }

    var hasUnfinishedWork: Bool { isMovingItems || trash.isEmptying || ask.isRunning || memory.isSaving }

    /// Lets a removal finish, and stops a question so that no CLI is left running.
    func finishBeforeQuitting() async {
        ask.cancel()
        trash.stop()
        await stopQuestions()
        while isMovingItems || trash.isEmptying {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await memory.finish()
    }
}
