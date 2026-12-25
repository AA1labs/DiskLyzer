import SwiftUI

/// A disk or folder while it is scanned. Every line keeps its height as the figures change.
struct ScanRow: View {
    let model: AppModel
    let progress: AppModel.ScanProgress
    let name: String
    let symbol: String
    @FocusState private var isOpenFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 30, weight: .light)).accessibilityHidden(true)
                figures
                Button("Open") { model.openChart() }
                    .buttonStyle(.appProminent)
                    .keyboardShortcut(.defaultAction)
                    .focused($isOpenFocused)
                    .disabled(!model.canOpenChart)
                    .accessibilityLabel("Open the chart of \(name) while it is scanned")
                    .help("Open the chart while the scan goes on")
                Button("Cancel") { model.cancelScan() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel scan of \(name)")
            }
            if let path = model.waitingOn { WaitingNotice(model: model, path: path) }
        }
        .padding(.vertical, 12)
        // The keyboard goes to Open, not to Cancel, as soon as the chart can be opened.
        .onChange(of: model.canOpenChart, initial: true) { _, canOpen in isOpenFocused = canOpen }
    }

    private var figures: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(name).font(.title3.weight(.light)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(Format.bytes(progress.bytes)) found, \(Format.count(progress.items, "item"))")
                    .monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            ProgressView()
                .progressViewStyle(.linear)
                .accessibilityLabel("Scanning \(name)")
            // A space holds the line before the first folder is known.
            Text(progress.folder.map(DisplayText.escaped) ?? " ")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
