import SwiftUI

/// The root's folders while they are read, each of which opens the chart inside it.
struct LiveFolderList: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let folders = model.liveFolders
        VStack(alignment: .leading, spacing: 4) {
            Text("Click a folder to explore while scanning")
                .font(.caption).foregroundStyle(Palette.secondary)
                .padding(.leading, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(folders) { LiveFolderRow(model: model, folder: $0) }
                }
                .animation(reduceMotion ? nil : .default, value: folders.map(\.id))
            }
            // The height does not depend on how many folders there are, so the page does not jump.
            .frame(minHeight: 66, maxHeight: 220)
            .onHover { model.holdLiveOrder($0) }
            .onDisappear { model.holdLiveOrder(false) }
        }
        .padding(.leading, 36)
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
        .buttonStyle(RowButtonStyle())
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

/// A whole row that can be clicked, lit under the pointer and darker while pressed.
private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @State private var isPointerOver = false

        var body: some View {
            configuration.label
                .frame(height: 22)
                .padding(.horizontal, 8)
                .background(background, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
                .onHover { isPointerOver = $0 }
        }

        private var background: Color {
            if configuration.isPressed { return Palette.code }
            return isPointerOver ? Palette.bubble : .clear
        }
    }
}
