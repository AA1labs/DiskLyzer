import AppKit
import DiskEngine
import SwiftUI

/// Every installed app, with a box to tick for each.
struct AppListPane: View {
    @Bindable var model: UninstallModel

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider().overlay(Palette.separator)
            list
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            TextField("Search", text: $model.search)
                .appField()
                .accessibilityLabel("Search applications")
            Picker("Sort by", selection: $model.sort) {
                ForEach(model.sortChoices, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            if model.sort == .size && model.isMeasuring {
                Text("Measuring. The list is sorted when all sizes are known.")
                    .font(.caption).foregroundStyle(Palette.secondary)
            }
        }
        .padding(12)
    }

    private var list: some View {
        List(model.visibleApps) { app in
            AppRow(model: model, app: app)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

private struct AppRow: View {
    let model: UninstallModel
    let app: InstalledApp

    private var name: String { DisplayText.escaped(app.name) }

    var body: some View {
        Toggle(isOn: Binding(get: { model.ticked.contains(app.path) }, set: { _ in model.toggle(app.path) })) {
            HStack(spacing: 8) {
                AppIcon(path: app.path, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(.caption).foregroundStyle(Palette.secondary).lineLimit(2)
                }
                Spacer(minLength: 6)
                Text(model.sizes[app.path].map { Format.bytes($0) } ?? "")
                    .monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.rowCheckbox)
        .disabled(!app.isRemovable || model.isRemoving)
        .contextMenu {
            Button("Show in Finder") { SystemActions.reveal(app.path) }
        }
    }

    private var detail: String {
        if let reason = app.blockedReason { return reason }
        let used = app.lastUsed.map { "used \(Format.age($0))" }
        return [app.version.map { "Version \(DisplayText.escaped($0))" }, used]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct AppIcon: View {
    let path: String
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
