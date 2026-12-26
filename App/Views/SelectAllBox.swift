import AppKit
import SwiftUI

/// Ticks or unticks a whole list. A dash shows that only some are ticked.
struct SelectAllBox: View {
    let state: TickState
    let toggle: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { state == .all }, set: { _ in toggle() })) { Text("Select All") }
            .toggleStyle(RowCheckboxStyle(isMixed: state == .some))
            .fixedSize()
            .padding(.vertical, 3)
            .accessibilityRepresentation {
                Button("Select All", action: toggle).accessibilityValue(state.rawValue)
            }
    }
}

extension View {
    /// Command-A does what Select All does, unless a text field has the keyboard.
    func selectAllShortcut(_ list: SweepModel) -> some View {
        background(SelectAllKey {
            guard !list.selectable().isEmpty else { return false }
            list.toggleAll()
            return true
        })
    }
}

/// Sees Command-A in its own window only, before the Edit menu does.
private struct SelectAllKey: NSViewRepresentable {
    let action: () -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { view.action = action }

    final class KeyView: NSView {
        var action: () -> Bool = { false }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if held == .command, event.characters?.lowercased() == "a",
               !(window?.firstResponder is NSText), action() {
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }
}
