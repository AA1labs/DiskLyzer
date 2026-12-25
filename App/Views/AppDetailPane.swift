import DiskEngine
import SwiftUI

/// What moving the ticked apps would take with it, or what the last move did.
struct AppDetailPane: View {
    let app: AppModel
    let model: UninstallModel

    var body: some View {
        let groups = model.groups
        if !groups.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups) { GroupRows(model: model, group: $0) }
                }
                .padding(14)
            }
        } else if let outcome = model.outcome {
            OutcomeView(app: app, model: model, outcome: outcome)
        } else {
            Text("Tick apps to see what would be removed with them.")
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .padding(20)
        }
    }
}

private struct GroupRows: View {
    let model: UninstallModel
    let group: UninstallGroup

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(path: group.app.path, size: 24)
            Text(DisplayText.escaped(group.app.name)).font(.title3.weight(.light)).lineLimit(1)
            Spacer()
            Text(model.sizes[group.app.path].map { Format.bytes($0) } ?? "")
                .monospacedDigit().foregroundStyle(Palette.secondary)
        }
        .padding(.top, 10)
        .contextMenu { Button("Show in Finder") { SystemActions.reveal(group.app.path) } }
        Text("The app itself, in \(Self.location(group.app.path))")
            .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
        ForEach(group.certain) { ItemLine(model: model, item: $0) }
        section("Possibly related", group.possible)
        section("Needs an administrator, not removed", group.admin)
        Divider().overlay(Palette.separator).padding(.top, 6)
    }

    @ViewBuilder private func section(_ title: String, _ items: [RelatedItem]) -> some View {
        if !items.isEmpty {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(Palette.secondary).padding(.top, 8)
            ForEach(items) { ItemLine(model: model, item: $0) }
        }
    }

    /// The library folder that holds an item, or else its whole folder.
    static func location(_ path: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        if let library = folder.range(of: "/Library/", options: .backwards) {
            return DisplayText.escaped("Library/" + folder[library.upperBound...])
        }
        return DisplayText.escaped((folder as NSString).abbreviatingWithTildeInPath)
    }
}

private struct ItemLine: View {
    let model: UninstallModel
    let item: RelatedItem

    var body: some View {
        Group {
            if item.needsAdministrator {
                content.padding(.leading, 26)
            } else {
                Toggle(isOn: Binding(get: { model.isChosen(item) }, set: { model.choose(item, $0) })) { content }
                    .toggleStyle(.rowCheckbox)
                    .disabled(model.isRemoving)
            }
        }
        .padding(.vertical, 2)
        .contextMenu { Button("Show in Finder") { SystemActions.reveal(item.path) } }
    }

    private var content: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(DisplayText.escaped((item.path as NSString).lastPathComponent))
                    .lineLimit(1).truncationMode(.middle)
                Text("\(item.kind.label) · \(GroupRows.location(item.path))")
                    .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                Text(DisplayText.escaped(item.reason))
                    .font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
        }
        .contentShape(Rectangle())
    }
}

private struct OutcomeView: View {
    let app: AppModel
    let model: UninstallModel
    let outcome: UninstallOutcome

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(outcome.title).font(.title3.weight(.light)).fixedSize(horizontal: false, vertical: true)
                if !outcome.restored && outcome.apps + outcome.files > 0 {
                    Text("Space is freed when you empty the Trash.").foregroundStyle(Palette.secondary)
                    HStack(spacing: 8) {
                        Button("Undo") { Task { await model.undo() } }
                            .disabled(model.lastRemovedAt == nil || model.isRemoving)
                        EmptyTrashButton(model: app)
                    }
                }
                if !outcome.problems.isEmpty {
                    Text(outcome.restored ? "Not put back" : "Not moved").fontWeight(.semibold).padding(.top, 6)
                    ForEach(outcome.problems) { problem($0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private func problem(_ problem: UninstallOutcome.Problem) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(DisplayText.escaped((problem.path as NSString).lastPathComponent))
                .lineLimit(1).truncationMode(.middle)
            Text(DisplayText.escaped(problem.reason))
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        .contextMenu { Button("Show in Finder") { SystemActions.reveal(problem.path) } }
        .accessibilityElement(children: .combine)
    }
}

extension RelatedKind {
    var label: String {
        switch self {
        case .applicationSupport: "Application Support"
        case .caches: "Cache"
        case .preferences: "Preferences"
        case .container: "Container"
        case .groupContainer: "Shared folder"
        case .logs: "Logs"
        case .savedState: "Saved state"
        case .httpStorage: "Web storage"
        case .webKit: "Web data"
        case .cookies: "Cookies"
        case .launchAgent: "Launch agent"
        case .launchDaemon: "Launch daemon"
        case .privilegedHelper: "Helper tool"
        case .applicationScripts: "Scripts"
        }
    }
}
