import SwiftUI

/// A disk or folder while it is scanned. Every line keeps its height as the figures change.
struct ScanRow: View {
    let model: AppModel
    let progress: AppModel.ScanProgress
    let name: String
    let symbol: String
    @FocusState private var isCancelFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 30, weight: .light)).accessibilityHidden(true)
                figures
                Button("Cancel") { model.cancelScan() }
                    .keyboardShortcut(.cancelAction)
                    .focused($isCancelFocused)
                    .accessibilityLabel("Cancel scan of \(name)")
            }
            if let path = model.waitingOn { waiting(path) }
        }
        .padding(.vertical, 12)
        .onAppear { isCancelFocused = true }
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

    private func waiting(_ path: String) -> some View {
        HStack {
            Text("Waiting for \(DisplayText.escaped(path)). macOS may be asking for permission.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Skip and Finish") { model.skipWaiting() }
        }
        .font(.callout)
    }
}
