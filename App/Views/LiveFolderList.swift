import SwiftUI

/// The root's folders while they are read, each of which opens the chart inside it.
struct LiveFolderList: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rows = 0
    private static let rowHeight: CGFloat = 22

    var body: some View {
        let folders = model.liveFolders
        VStack(alignment: .leading, spacing: 4) {
            Text("Click a folder to explore while scanning")
                .font(.caption).foregroundStyle(Palette.secondary)
                .padding(.leading, 8)
            PageScroll {
                LazyVStack(spacing: 0) {
                    ForEach(folders) { LiveFolderRow(model: model, folder: $0) }
                }
                .animation(reduceMotion ? nil : .default, value: folders.map(\.id))
            }
            .frame(height: CGFloat(rows) * Self.rowHeight)
            .onHover { model.holdLiveOrder($0) }
            .onDisappear { model.holdLiveOrder(false) }
        }
        .onChange(of: folders.count, initial: true) { _, count in
            rows = LiveListHeight.rows(showing: rows, folders: count)
        }
        .animation(reduceMotion ? nil : .default, value: rows)
        // The rows' hover reaches past the text, which lines up with the disk block.
        .padding(.horizontal, -8)
        .padding(.bottom, 6)
    }
}

private struct LiveFolderRow: View {
    let model: AppModel
    let folder: LiveFolder

    var body: some View {
        Button { model.openChart(folder.id) } label: {
            HStack(spacing: 8) {
                Text(DisplayText.escaped(folder.name)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(folder.sizeText).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
                state.frame(width: 16, height: 16)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.secondary)
            }
        }
        .buttonStyle(RowButtonStyle(height: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(folder.spokenLabel)
        .accessibilityHint("Opens the chart inside this folder")
        .accessibilityAction { model.openChart(folder.id) }
    }

    @ViewBuilder private var state: some View {
        switch folder.state {
        case .finished: Image(systemName: "checkmark").foregroundStyle(Palette.secondary).help("Finished")
        case .reading: ProgressView().controlSize(.mini).help("Still reading")
        case .waiting: Color.clear
        }
    }
}
