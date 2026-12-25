import Observation

/// The block under the pointer. It changes many times a second while the list scrolls, so each
/// row watches a flag of its own and only the two that change are drawn again.
@Observable @MainActor final class HoverState {
    @Observable @MainActor final class Flag {
        fileprivate(set) var isOn: Bool

        fileprivate init(isOn: Bool) { self.isOn = isOn }
    }

    private(set) var id: String?
    /// The same, for making a flag without tying the row that asks to every change.
    @ObservationIgnored private var current: String?
    @ObservationIgnored private var flags: [String: Flag] = [:]

    func move(to next: String?) {
        guard next != id else { return }
        id.map { flags[$0]?.isOn = false }
        next.map { flags[$0]?.isOn = true }
        current = next
        id = next
    }

    func flag(for row: String) -> Flag {
        if let known = flags[row] { return known }
        let made = Flag(isOn: row == current)
        flags[row] = made
        return made
    }
}
