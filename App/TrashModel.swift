import DiskEngine
import Foundation
import Observation
import SwiftUI
import Synchronization

/// Emptying the Trash: look, ask once, delete for good, say what happened.
@Observable @MainActor final class TrashModel {
    enum Stage: Equatable {
        case idle, looking
        case confirming(TrashContents)
        case emptying(TrashProgress)
        case done(TrashReport)
        case failed(String)
    }

    private(set) var stage = Stage.idle
    /// What was in the Trash when it was last looked at here.
    private(set) var look: TrashLook?
    /// When something was last deleted, to tell that a scan is out of date.
    private(set) var removedAt: Date?
    /// Whether something is being moved to the Trash or put back.
    var isBusyElsewhere: @MainActor () -> Bool = { false }
    /// Runs after anything was deleted, with what the Trash still holds.
    var emptied: @MainActor (UInt64?) -> Void = { _ in }

    private var emptier: TrashEmptier
    private let announce: @MainActor (String) -> Void
    @ObservationIgnored private var stopFlag = StopFlag()

    init(emptier: TrashEmptier = TrashEmptier(),
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }) {
        self.emptier = emptier
        self.announce = announce
    }

    /// From the question until the deleting has ended.
    var isBusy: Bool {
        switch stage {
        case .looking, .confirming, .emptying: true
        case .idle, .done, .failed: false
        }
    }

    var isEmptying: Bool { if case .emptying = stage { true } else { false } }

    /// Looks in the Trash and asks. Nothing is deleted here.
    func ask() async {
        guard !isBusy, !isBusyElsewhere() else { return }
        stage = .looking
        do {
            let found = try await emptier.look()
            look = TrashLook(bytes: found.bytes)
            if stage == .looking { stage = .confirming(found) }
        } catch {
            look = TrashLook(bytes: nil)
            if stage == .looking { stage = .failed(error.localizedDescription) }
        }
    }

    /// Closes the question or the result. Deleting is stopped with `stop`.
    func cancel() {
        if !isEmptying { stage = .idle }
    }

    func stop() { stopFlag.set() }

    func confirm() async {
        guard case .confirming(let contents) = stage, !isBusyElsewhere() else { return }
        stopFlag = StopFlag()
        stage = .emptying(TrashProgress(done: 0, total: contents.entries.count, freedBytes: 0))
        announce("Emptying the Trash")
        let report = await emptier.empty(contents, shouldStop: { [stopFlag] in stopFlag.isSet }, progress: { now in
            Task { @MainActor [weak self] in self?.show(now) }
        })
        let left = try? await emptier.look().bytes
        look = TrashLook(bytes: left)
        stage = .done(report)
        if report.removed > 0 || report.freedBytes > 0 { removedAt = .now }
        emptied(left)
        announce("Freed \(Format.bytes(report.freedBytes))")
    }

    /// Progress can arrive late, so it never goes back or replaces the result.
    private func show(_ now: TrashProgress) {
        guard case .emptying(let shown) = stage, now.done > shown.done else { return }
        stage = .emptying(now)
    }

    #if DEBUG
    /// Points it at a made-up Trash.
    func use(_ made: TrashEmptier) { emptier = made }

    /// The middle of emptying, for a picture. Nothing is deleted.
    func showSampleProgress(_ sample: TrashProgress) { stage = .emptying(sample) }
    #endif
}

private final class StopFlag: Sendable {
    private let flag = Mutex(false)
    var isSet: Bool { flag.withLock { $0 } }
    func set() { flag.withLock { $0 = true } }
}
