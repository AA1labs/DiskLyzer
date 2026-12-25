import DiskInsight
import SwiftUI

/// The exact text that will be sent.
struct PromptPreview: View {
    let text: String
    let provider: Provider
    let send: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Prompt for \(provider.label)").font(.title3.weight(.light))
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send") {
                    dismiss()
                    send()
                }
                .buttonStyle(.appProminent)
            }
        }
        .padding(18)
        .frame(width: 620, height: 480)
        .presentationBackground(Palette.sheet)
    }
}
