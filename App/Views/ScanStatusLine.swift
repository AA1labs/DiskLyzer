import DiskEngine
import SwiftUI

/// Above the chart while the scan goes on.
struct ScanStatusLine: View {
    let model: AppModel
    let progress: AppModel.ScanProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Scanning... \(Format.bytes(progress.bytes)) found").monospacedDigit()
                Spacer()
                Button("Cancel") { model.cancelScan() }
                    .accessibilityLabel("Cancel scan")
            }
            if let path = model.waitingOn { WaitingNotice(model: model, path: path) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        Divider().overlay(Palette.separator)
    }
}

/// A folder that does not answer, and the way past it.
struct WaitingNotice: View {
    let model: AppModel
    let path: String
    /// Keeps the button beside the text instead of at the far edge.
    var isCompact = false

    var body: some View {
        HStack(spacing: 12) {
            Text("Waiting for \(DisplayText.escaped(path)). macOS may be asking for permission.")
                .fixedSize(horizontal: false, vertical: true)
            if !isCompact { Spacer() }
            Button("Skip and Finish") { model.skipWaiting() }
        }
        .font(.callout)
    }
}

extension AppModel {
    /// A size, marked while it may still grow.
    func sizeText(_ info: NodeInfo) -> String {
        Format.bytes(info.bytes) + (info.kind == .folder && isPartial(info.id) ? " so far" : "")
    }
}

extension View {
    /// Disables a control until the scan has finished, and says why.
    func availableWhenComplete(_ model: AppModel, help: String = "") -> some View {
        let reason = model.isComplete ? "" : AppModel.unavailableReason
        return disabled(!model.isComplete)
            .help(model.isComplete ? help : reason)
            .accessibilityHint(reason)
    }
}
