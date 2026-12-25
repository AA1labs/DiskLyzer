import DiskEngine
import SwiftUI

/// The right-click actions, shared by the map and the list.
struct NodeMenu: View {
    let model: AppModel
    let id: NodeID
    /// The file lists put Finder first.
    var finderFirst = false
    /// Why this item cannot be removed on its own.
    var blocked: String?
    /// In place of the plain move, where more has to be checked.
    var trash: (() -> Void)?
    var allowsCollect = true

    var body: some View {
        if let snapshot = model.snapshot, let info = snapshot.info(id) {
            let path = snapshot.path(of: id)
            Text(DisplayText.escaped(info.name))
            Divider()
            if !model.isComplete { Text(AppModel.unavailableReason) }
            if finderFirst {
                places(path, isFolder: info.kind == .folder)
                Divider()
                actions
            } else {
                actions
                Divider()
                places(path, isFolder: info.kind == .folder)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(finderFirst ? "Ask \(model.ask.provider.label)" : "Ask") { model.askAbout(id) }
            .availableWhenComplete(model)
        Button("Move to Trash") {
            if let trash { trash() } else { Task { await model.moveToTrash([id], announce: true) } }
        }
        .disabled(blocked != nil || model.refusal(for: id) != nil)
        if !allowsCollect {
            EmptyView()
        } else if model.collector.contains(id) {
            Button("Remove from Review List") { model.collector.drop(id) }
        } else {
            Button("Add to Review List") { model.collect(id) }
                .disabled(blocked != nil)
                .availableWhenComplete(model)
        }
        if let blocked { Text(blocked) }
    }

    @ViewBuilder private func places(_ path: String?, isFolder: Bool) -> some View {
        Button("Reveal in Finder") { path.map(SystemActions.reveal) }
            .disabled(path == nil)
        Button("Open in Terminal") {
            path.map { SystemActions.openInTerminal($0, isFolder: isFolder) }
        }
        .disabled(path == nil)
        Button("Copy Path") { path.map(SystemActions.copy) }
            .disabled(path == nil)
    }
}

/// Dragging an item carries only its id within the current scan.
enum DragPayload {
    private static let prefix = "disklyzer-node:"

    static func provider(for id: NodeID?) -> NSItemProvider {
        guard let id else { return NSItemProvider() }
        return NSItemProvider(object: "\(prefix)\(id)" as NSString)
    }

    static func node(from text: String) -> NodeID? {
        guard text.hasPrefix(prefix) else { return nil }
        return NodeID(text.dropFirst(prefix.count))
    }
}

/// What the pointer is over, shown under the map.
struct HoverCaption: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 2) {
            if let block = model.hovered.flatMap({ model.map.blocks[$0] }),
               let snapshot = model.snapshot {
                if let id = block.node, let info = snapshot.info(id) {
                    Text("\(info.name)  \(model.sizeText(info))")
                    Text(snapshot.path(of: id) ?? "Path cannot be shown exactly")
                        .font(.caption).foregroundStyle(Palette.secondary)
                } else {
                    Text("Smaller objects")
                    Text("Small files and folders, grouped").font(.caption).foregroundStyle(Palette.secondary)
                }
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(height: 36)
        .padding(.horizontal, 12)
    }
}
