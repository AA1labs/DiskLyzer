import DiskEngine
import Foundation

/// One folder of the root, as far as the running scan has read it.
struct LiveFolder: Identifiable, Equatable, Sendable {
    let id: NodeID
    let name: String
    let bytes: UInt64
    let isFinished: Bool

    enum State { case waiting, reading, finished }

    /// Nothing is known of an unfinished folder until something in it has been read.
    var state: State { isFinished ? .finished : bytes == 0 ? .waiting : .reading }

    var sizeText: String {
        switch state {
        case .waiting: "Waiting"
        case .reading: Format.bytes(bytes) + " so far"
        case .finished: Format.bytes(bytes)
        }
    }

    var spokenLabel: String {
        let status = switch state {
        case .waiting: "waiting"
        case .reading: "\(sizeText), still reading"
        case .finished: "\(sizeText), finished"
        }
        return "\(DisplayText.escaped(name)), \(status)"
    }
}

/// How many rows the live list has room for. It only grows, so that the page does not jump.
enum LiveListHeight {
    static let most = 6

    static func rows(showing: Int, folders: Int) -> Int { max(showing, min(folders, most)) }
}

/// The newest picture of a running scan, which the screens take from at their own pace.
struct LiveScan {
    private(set) var latest: DiskSnapshot?
    private(set) var finished: Set<NodeID> = []
    /// The root's folders, largest first as of the last sort.
    private(set) var folders: [LiveFolder] = []
    private var sortedAt: ContinuousClock.Instant?
    /// When the chart last took a picture.
    var shownAt: ContinuousClock.Instant?
    /// True once the user has opened the chart, who then decides where to be when the scan ends.
    var isOpened = false
    /// True while the pointer is over the list, so that no row moves from under it.
    private var isHeld = false

    /// Sizes and states follow every update. The order changes only every `sortEvery`, and not while held.
    func taking(_ snapshot: DiskSnapshot, finished: Set<NodeID>, sortEvery: Duration,
                now: ContinuousClock.Instant) -> LiveScan {
        var next = self
        next.latest = snapshot
        next.finished = finished
        let found = snapshot.children(of: 0).filter { $0.kind == .folder }.map {
            LiveFolder(id: $0.id, name: $0.name, bytes: $0.bytes, isFinished: finished.contains($0.id))
        }
        if !isHeld && sortedAt.map({ now - $0 >= sortEvery }) ?? true {
            next.folders = found
            // Before any size is known the order means nothing, so the next update sorts again.
            next.sortedAt = found.contains { $0.bytes > 0 } ? now : nil
        } else {
            next.folders = Self.keepingOrder(of: folders, for: found)
        }
        return next
    }

    /// Letting go sorts at once.
    func holdingOrder(_ held: Bool, now: ContinuousClock.Instant) -> LiveScan {
        var next = self
        next.isHeld = held
        guard !held, isHeld, let latest else { return next }
        return next.taking(latest, finished: finished, sortEvery: .zero, now: now)
    }

    /// `found` in the order of `old`, with those that are new at the end.
    private static func keepingOrder(of old: [LiveFolder], for found: [LiveFolder]) -> [LiveFolder] {
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        let known = Set(old.map(\.id))
        return old.compactMap { byID[$0.id] } + found.filter { !known.contains($0.id) }
    }
}

extension AppModel {
    /// The live figures of a running scan.
    struct ScanProgress: Equatable {
        let url: URL
        var bytes: UInt64 = 0
        var items = 0
        var folder: String?

        func updated(by update: ScanUpdate) -> ScanProgress {
            let root = update.snapshot.info(0)
            return ScanProgress(url: url, bytes: root?.bytes ?? 0,
                                items: (root?.fileCount ?? 0) + (root?.folderCount ?? 0),
                                folder: update.currentFolder ?? folder)
        }
    }
}
