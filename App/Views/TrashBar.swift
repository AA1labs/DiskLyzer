import DiskEngine
import SwiftUI

/// Above the collector after "Move to Trash" in the list or map, until the next action.
struct TrashBar: View {
    let model: AppModel

    var body: some View {
        if let ids = model.removal.announced, let first = ids.first,
           let item = model.removal.records[first]?.item {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(DisplayText.escaped((item.path as NSString).lastPathComponent)) moved to Trash")
                        .lineLimit(1).truncationMode(.middle)
                    if let error = model.removal.errors[first] {
                        Text(DisplayText.escaped(error)).font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if model.removal.reminder == .bar {
                        TrashReminder()
                    }
                }
                Spacer()
                Button("Undo") { Task { await model.undo(ids) } }
                    .disabled(!ids.contains(where: model.canUndo))
                EmptyTrashButton(model: model)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Divider().overlay(Palette.separator) }
        }
    }
}
