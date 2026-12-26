import AppKit
import SwiftUI

/// Whether any of the window can be seen, so that the animation stops while it cannot.
struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.changed = { if isVisible != $0 { isVisible = $0 } }
    }

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let centre = NotificationCenter.default
            centre.removeObserver(self)
            guard let window else { return }
            centre.addObserver(self, selector: #selector(look),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }

        @objc private func look() {
            guard let window else { return }
            changed(window.occlusionState.contains(.visible))
        }
    }
}
