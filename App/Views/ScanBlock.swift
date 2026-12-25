import SwiftUI

/// A running scan, in the place and shape of the disk block. Every line keeps its height.
struct ScanBlock: View {
    let model: AppModel
    let progress: AppModel.ScanProgress
    let name: String
    /// A space for a folder, so that nothing moves.
    let detail: String
    @FocusState private var isOpenFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            DiskBlock(name: name, detail: detail, figure: Format.bytes(progress.bytes),
                      note: "found, \(Format.count(progress.items, "item"))") {
                ProgressView()
                    .progressViewStyle(.linear)
                    .accessibilityLabel("Scanning \(name)")
            } caption: {
                VStack(alignment: .leading, spacing: 8) {
                    // A space holds the line before the first folder is known.
                    Text(progress.folder.map(DisplayText.escaped) ?? " ")
                        .lineLimit(1).truncationMode(.middle)
                    if let path = model.waitingOn {
                        WaitingNotice(model: model, path: path, isCompact: true).foregroundStyle(Palette.text)
                    }
                }
            } buttons: {
                buttons
            }
            // No room is kept before there is a folder to show.
            if !model.liveFolders.isEmpty { LiveFolderList(model: model) }
        }
        .animation(reduceMotion ? nil : .default, value: model.liveFolders.isEmpty)
        // The keyboard goes to Open, not to Cancel, as soon as the chart can be opened.
        .onChange(of: model.canOpenChart, initial: true) { _, canOpen in isOpenFocused = canOpen }
    }

    @ViewBuilder private var buttons: some View {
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
}
