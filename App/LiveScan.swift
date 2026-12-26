import DiskEngine
import Foundation

/// The newest picture of a running scan, which the chart takes from at its own pace.
struct LiveScan {
    private(set) var latest: DiskSnapshot?
    private(set) var finished: Set<NodeID> = []
    /// When the chart last took a picture.
    var shownAt: ContinuousClock.Instant?
    /// True once the user has opened the chart, who then decides where to be when the scan ends.
    var isOpened = false

    func taking(_ snapshot: DiskSnapshot, finished: Set<NodeID>) -> LiveScan {
        var next = self
        next.latest = snapshot
        next.finished = finished
        return next
    }
}

extension AppModel {
    /// The live figures of a running scan.
    struct ScanProgress: Equatable {
        let url: URL
        var bytes: UInt64 = 0
        var items = 0
        /// The volume's used space, when a whole volume is scanned.
        var used: UInt64?
        var gauge = ScanGauge.empty

        func updated(by update: ScanUpdate) -> ScanProgress {
            let root = update.snapshot.info(0)
            let found = root?.bytes ?? 0
            return ScanProgress(url: url, bytes: found, items: (root?.fileCount ?? 0) + (root?.folderCount ?? 0),
                                used: used, gauge: gauge.taking(found: found, used: used))
        }
    }
}
