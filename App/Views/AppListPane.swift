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
            if model.isLoading && model.apps.isEmpty {
                early
            } else {
                list
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            TextField("Search", text: $model.search)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search applications")
            Picker("Sort by", selection: $model.sort) {
                ForEach(model.sortChoices, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
        .padding(12)
    }

    /// Names only, until versions and ownership are known and apps can be ticked.
    private var early: some View {
        VStack(spacing: 0) {
            ProgressView("Reading applications").controlSize(.small).padding(8)
            List(model.earlyPaths, id: \.self) { path in
                HStack(spacing: 8) {
                    AppIcon(path: path, size: 28)
                    Text(DisplayText.escaped(((path as NSString).lastPathComponent as NSString).deletingPathExtension))
                        .lineLimit(1).truncationMode(.middle)
                }
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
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
        .toggleStyle(.checkbox)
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
