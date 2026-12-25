import DiskEngine
import SwiftUI

/// What is ticked, what stands in the way, and the one button that moves it.
struct UninstallFooter: View {
    let model: UninstallModel

    var body: some View {
        if !model.ticked.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !model.running.isEmpty { runningLine }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.summaryText).monospacedDigit()
                        if model.needsPassword {
                            Text("macOS will ask for your password.").font(.caption).foregroundStyle(Palette.secondary)
                        }
                    }
                    Spacer()
                    if model.isFinding || model.isRemoving {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(model.isRemoving ? "Moving" : "Looking for files")
                    }
                    Button("Move to Trash") { Task { await model.moveToTrash() } }
                        .buttonStyle(.appProminent)
                        .disabled(!model.canMove)
                        .fixedSize()
                }
            }
            .padding(14)
            .overlay(alignment: .top) { Divider().overlay(Palette.separator) }
        }
    }

    private var runningLine: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Running: \(model.running.map { DisplayText.escaped($0.name) }.joined(separator: ", "))")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Quit Apps") { model.quitRunning() }.fixedSize()
        }
    }
}
