import Foundation
import Observation

/// Whether the chat column shows and how wide it is, remembered between launches.
@Observable @MainActor final class ChatPane {
    static let widths: ClosedRange<Double> = 340...720
    static let defaultWidth = 420.0
    static let listWidth = 340.0
    static let mapMinimumWidth = 380.0
    static let windowMinimumWidth = 980.0
    private static let openKey = "chatOpen"
    private static let widthKey = "chatWidth"

    var isOpen: Bool {
        didSet { defaults.set(isOpen, forKey: Self.openKey) }
    }
    private(set) var width: Double {
        didSet { defaults.set(width, forKey: Self.widthKey) }
    }
    /// The question being typed, kept while the column is hidden.
    var draftText = ""
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        isOpen = defaults.object(forKey: Self.openKey) as? Bool ?? true
        width = Self.clamped(defaults.object(forKey: Self.widthKey) as? Double ?? Self.defaultWidth)
    }

    private static func clamped(_ width: Double) -> Double {
        min(max(width, widths.lowerBound), widths.upperBound)
    }

    func resize(to width: Double) { self.width = Self.clamped(width) }

    /// The width to draw in a window this wide, so that the map and the list keep theirs.
    func width(fitting total: Double) -> Double {
        // Two one-point dividers sit between the columns.
        Self.clamped(min(width, total - Self.mapMinimumWidth - Self.listWidth - 2))
    }

    static func minimumWindowWidth(chatOpen: Bool) -> Double {
        chatOpen ? max(windowMinimumWidth, mapMinimumWidth + listWidth + widths.lowerBound + 2) : windowMinimumWidth
    }
}

/// Where the conversation is scrolled to, used to decide whether to follow new text.
struct ScrollState: Equatable {
    let offset: Double
    let content: Double
    let container: Double

    private var isAtBottom: Bool { offset + container >= content - 24 }

    /// Only the reader moves up, so that stops following. Reaching the bottom starts it again.
    static func following(_ following: Bool, from old: ScrollState, to new: ScrollState) -> Bool {
        if new.isAtBottom { return true }
        if new.offset < old.offset - 0.5 && new.content >= old.content && new.container == old.container {
            return false
        }
        return following
    }
}
