import SwiftUI

/// The root's folders while they are read, each of which opens the chart inside it.
struct LiveFolderList: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let folders = model.liveFolders
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(folders) { row($0) }
            }
            .animation(reduceMotion ? nil : .default, value: folders.map(\.id))
        }
        // The height does not depend on how many folders there are, so the page does not jump.
        .frame(minHeight: 66, maxHeight: 220)
        .padding(.leading, 44)
        .padding(.bottom, 6)
    }

    private func row(_ folder: LiveFolder) -> some View {
        let name = DisplayText.escaped(folder.name)
        let size = folder.isFinished ? Format.bytes(folder.bytes)
            : folder.bytes == 0 ? "Waiting" : Format.bytes(folder.bytes) + " so far"
        return Button { model.openChart(folder.id) } label: {
            HStack(spacing: 8) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(size).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                state(folder.isFinished).frame(width: 16, height: 16)
            }
            .frame(height: 22)
            .padding(.trailing, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(name), \(size), \(folder.isFinished ? "finished" : "still reading")")
        .accessibilityHint("Opens the chart inside this folder")
        .accessibilityAction { model.openChart(folder.id) }
    }

    @ViewBuilder private func state(_ isFinished: Bool) -> some View {
        if isFinished {
            Image(systemName: "checkmark").foregroundStyle(.secondary).help("Finished")
        } else {
            ProgressView().controlSize(.mini).help("Still reading")
        }
    }
}
