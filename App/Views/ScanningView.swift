import SwiftUI

/// The start screen while a scan runs.
struct ScanningView: View {
    let model: AppModel
    let progress: AppModel.ScanProgress
    @FocusState private var isOpenFocused: Bool

    var body: some View {
        AnalysingView(now: progress.analysing(name: name), delay: .zero) {
            VStack(spacing: 14) {
                HStack(spacing: 12) { buttons }
                    .controlSize(.large)
                if let path = model.waitingOn {
                    WaitingNotice(model: model, path: path, isCompact: true)
                        .frame(maxWidth: 560)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The keyboard goes to Open, not to Stop, as soon as the chart can be opened.
        .onChange(of: model.canOpenChart, initial: true) { _, canOpen in isOpenFocused = canOpen }
    }

    private var name: String {
        model.volumes.first { $0.url == model.scanRow }?.name
            ?? DisplayText.escaped(progress.url.lastPathComponent)
    }

    @ViewBuilder private var buttons: some View {
        Button("Open") { model.openChart() }
            .buttonStyle(.appProminent)
            .keyboardShortcut(.defaultAction)
            .focused($isOpenFocused)
            .disabled(!model.canOpenChart)
            .accessibilityLabel("Open the chart of \(name) while it is scanned")
            .help("Open the chart while the scan goes on")
        Button("Stop") { model.cancelScan() }
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Stop scan of \(name)")
    }
}
