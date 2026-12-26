import DiskEngine
import Foundation

/// Keeping the last finished scan between launches.
extension AppModel {
    /// Reads the saved scan in the background. A scan started meanwhile wins.
    func loadRememberedScan() {
        guard memory.remembers, let store = memory.store else { return }
        let number = scanNumber
        let writing = memory.writing
        memory.loadTask = Task { [weak self] in
            await writing?.value
            let scan = await Task.detached { store.read() }.value
            guard let self, let scan, !Task.isCancelled, number == scanNumber, snapshot == nil else { return }
            adopt(scan)
        }
    }

    /// As after a finished scan, but the screen stays where it is.
    private func adopt(_ scan: RememberedScan) {
        rootURL = URL(fileURLWithPath: scan.snapshot.rootPath, isDirectory: true)
        memory.volume = scan.volume
        volume = scan.volume
        base = scan.snapshot
        snapshot = scan.snapshot
        scannedAt = scan.finished
        isComplete = true
        refreshVolumes()
        refreshLayout()
        // Replaying a long history takes longer than scanning again.
        if Date.now.timeIntervalSince(scan.finished) < 86400, let event = scan.snapshot.eventID {
            watcher = watch(scan.snapshot.rootPath, event)
        }
    }

    func rememberScan(now: Bool) {
        guard memory.remembers, now || !memory.isForgotten, isComplete, let snapshot, let scannedAt else { return }
        memory.save(RememberedScan(snapshot: snapshot, finished: scannedAt, volume: volume), now: now)
    }

    /// When the open scan was made, if it is one kept from earlier.
    var rememberedDate: Date? { snapshot?.isRemembered == true ? scannedAt : nil }

    var isOldRememberedScan: Bool {
        isComplete && rememberedDate.map { Date.now.timeIntervalSince($0) > 3600 } == true
    }

    /// A remembered scan keeps the volume figures of its own time, so that growth since then is not
    /// shown as hidden space. Only what was deleted from it for good is added to the free space.
    func refreshScanVolume() {
        refreshVolumes()
        guard snapshot?.isRemembered == true else {
            volume = volume.flatMap { old in volumes.first { $0.url == old.url } }
            return
        }
        let freed = removal.records.values
            .filter { $0.method == .permanent || !$0.isInTrash }
            .reduce(UInt64(0)) { $0 + $1.item.bytes }
        volume = memory.volume?.freeing(freed)
    }

    // MARK: Settings

    func setRemembering(_ on: Bool) {
        memory.isOn = on
        if on { rememberScan(now: true) } else { memory.forget() }
    }

    var canForgetScan: Bool { memory.hasFile || memory.isSaving || finishedScan != nil }

    func forgetLastScan() {
        memory.forget()
        if finishedScan != nil && !isRemoving { closeScan() }
    }
}
