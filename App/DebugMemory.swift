#if DEBUG
import AppKit
import SwiftUI

/// The remembered scan's screens, over a made-up store given with `--store`.
@MainActor enum DebugMemory {
    /// Drawn instead of the main window when set.
    private(set) static var settings: NSWindow?

    static func show(_ state: String, in model: AppModel) {
        switch state {
        case "memory-chart":
            model.scannedAt = .now.addingTimeInterval(-2 * 86_400)
            model.showResults()
        case "memory-settings":
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsWindow(model: model)))
            window.title = "DiskLyzer Settings"
            window.appearance = NSAppearance(named: .darkAqua)
            window.alphaValue = 0
            window.orderBack(nil)
            settings = window
        default: break
        }
    }
}
#endif
