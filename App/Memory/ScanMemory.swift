import DiskEngine
import Foundation
import Observation

/// Saves and forgets the last scan, one operation at a time and off the main thread.
@Observable @MainActor final class ScanMemory {
    private static let key = "rememberLastScan"

    let store: ScanStore?
    private let defaults: UserDefaults
    /// The setting "Remember the last scan".
    var isOn: Bool {
        didSet { defaults.set(isOn, forKey: Self.key) }
    }
    private(set) var hasFile: Bool
    /// Set by Forget, so that a removal afterwards does not write the scan again.
    private(set) var isForgotten = false
    /// How long removals are gathered before they are written.
    var delay = Duration.seconds(2)
    /// The volume figures saved with the scan that was loaded.
    var volume: VolumeInfo?
    var loadTask: Task<Void, Never>?
    private(set) var writing: Task<Void, Never>?
    private var pending: RememberedScan?
    private var timer: Task<Void, Never>?
    private var writes = 0

    var remembers: Bool { store != nil && isOn }
    var isSaving: Bool { pending != nil || writes > 0 }

    init(store: ScanStore?, defaults: UserDefaults) {
        self.store = store
        self.defaults = defaults
        isOn = defaults.object(forKey: Self.key) as? Bool ?? true
        hasFile = store?.exists ?? false
    }

    /// `now` is for a scan that has just finished. Changes to it wait a moment for more.
    func save(_ scan: RememberedScan, now: Bool) {
        if now { isForgotten = false }
        pending = scan
        timer?.cancel()
        guard !now else { return flush() }
        let delay = delay
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// Writes what is waiting.
    func flush() {
        timer?.cancel()
        guard let store, let scan = pending else { return }
        pending = nil
        enqueue {
            do {
                try store.write(scan.data())
            } catch {
                NSLog("The scan was not saved: %@", error.localizedDescription)
            }
        }
    }

    /// Returns once everything is on disk.
    func finish() async {
        flush()
        await writing?.value
    }

    func forget() {
        loadTask?.cancel()
        timer?.cancel()
        pending = nil
        isForgotten = true
        guard let store else { return }
        // At once, and again behind a write that is still going.
        store.delete()
        hasFile = false
        if writes > 0 { enqueue { store.delete() } }
    }

    private func enqueue(_ work: @escaping @Sendable () -> Void) {
        let previous = writing
        writes += 1
        writing = Task {
            await previous?.value
            await Task.detached(operation: work).value
            writes -= 1
            hasFile = store?.exists ?? false
        }
    }
}
