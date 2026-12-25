import DiskEngine
import SwiftUI

/// The largest files at or below the folder shown.
struct LargeFilesView: View {
    @Bindable var model: AppModel

    var body: some View {
        @Bindable var files = model.files
        VStack(spacing: 0) {
            header(filter: $files.filter)
            Divider().overlay(Palette.separator)
            if files.visible.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            if files.rows.contains(where: { model.fileState($0).isGone }) { TrashReminder().padding(.vertical, 4) }
        }
    }

    private func header(filter: Binding<String>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Large files in \(model.breadcrumb.last.map(model.title).map(DisplayText.escaped) ?? "")")
                    .font(.system(size: 22, weight: .light)).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text("Largest first, at most \(LargeFilesModel.limit). Files under about 1 MB are not listed.")
                    .font(.caption).foregroundStyle(Palette.secondary)
            }
            Spacer()
            TextField("Filter by name", text: filter)
                .appField()
                .frame(width: 200)
                .accessibilityLabel("Filter files by name")
        }
        .padding(14)
    }

    @ViewBuilder private var empty: some View {
        if model.files.isLoading {
            ProgressView("Listing files").controlSize(.small)
        } else {
            Text(model.files.rows.isEmpty ? "No files of 1 MB or more here." : "No name matches.")
                .foregroundStyle(Palette.secondary)
        }
    }

    private var list: some View {
        List(model.files.visible, selection: $model.selection) { row in
            LargeFileLine(model: model, row: row)
                .listRowSeparator(.hidden)
                .itemProvider { model.dragProvider(for: row.blocked == nil ? row.id : nil) }
                .tag(row.id)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: NodeID.self) { ids in
            if let id = ids.first {
                NodeMenu(model: model, id: id, finderFirst: true, blocked: model.files.blocked(id))
            }
        } primaryAction: { ids in
            if let path = ids.first.flatMap({ model.snapshot?.path(of: $0) }) { SystemActions.reveal(path) }
        }
    }
}

private struct LargeFileLine: View {
    let model: AppModel
    let row: FileRow

    private var name: String { DisplayText.escaped(row.name) }

    var body: some View {
        let state = model.fileState(row)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle).strikethrough(state.isGone)
                Text(DisplayText.escaped(row.location))
                    .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                note(state)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            Text(Format.bytes(row.bytes)).monospacedDigit().frame(width: 76, alignment: .trailing)
            Text(Format.age(row.modified)).font(.callout).foregroundStyle(Palette.secondary)
                .lineLimit(1).frame(width: 96, alignment: .trailing)
            // A stack, so that the column keeps its width where there is no button.
            HStack { action(state) }.frame(width: 122, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private func note(_ state: RowState) -> some View {
        if let blocked = row.blocked {
            Label(blocked, systemImage: row.packagePath == nil ? "lock" : "shippingbox")
                .font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let error = model.removal.errors[row.id] {
            Label(DisplayText.escaped(error), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else if case .inTrash = state {
            Text("In the Trash").font(.caption).foregroundStyle(Palette.secondary)
        }
    }

    @ViewBuilder private func action(_ state: RowState) -> some View {
        switch state {
        case .available:
            Button("Move to Trash") { Task { await model.trashFile(row.id) } }
                .accessibilityLabel("Move \(name) to Trash")
        case .working:
            ProgressView().controlSize(.small).accessibilityLabel("Working on \(name)")
        case .inTrash(let canUndo):
            Button("Undo") { Task { await model.undo([row.id]) } }
                .disabled(!canUndo)
                .accessibilityLabel("Undo moving \(name) to Trash")
        case .refused:
            if let package = row.packagePath {
                Button("Show Package") { SystemActions.reveal(package) }
                    .accessibilityLabel("Reveal the package that holds \(name)")
            }
        case .deleted, .removed:
            Text("Removed").foregroundStyle(Palette.secondary)
        }
    }
}
