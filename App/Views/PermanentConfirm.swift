import SwiftUI

/// The one confirmation for deleting for good. Cancel is the default and Return never deletes.
struct PermanentConfirm<Details: View>: View {
    let question: String
    var action = "Delete Permanently"
    let confirm: () -> Void
    let cancel: () -> Void
    @ViewBuilder let details: Details
    /// The button wakes late, so that a double click cannot pass through the confirmation.
    @State private var isArmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("This cannot be undone", systemImage: "exclamationmark.octagon")
                .font(.title2)
                .foregroundStyle(Palette.destructive)
            Text(question).font(.title3.weight(.light))
            details
            buttons
        }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isArmed = true }
        }
    }

    private var buttons: some View {
        HStack {
            // No shortcut on purpose. It also sits away from the button that opened this step.
            Button(role: .destructive, action: confirm) {
                Text(action).foregroundStyle(Palette.destructive)
            }
            .disabled(!isArmed)
            Spacer()
            Button("Cancel", role: .cancel, action: cancel)
                .buttonStyle(.appProminent)
                .keyboardShortcut(.defaultAction)
        }
        // Escape cancels too.
        .background {
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}
