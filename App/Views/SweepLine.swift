import DiskEngine
import SwiftUI

/// One found item. The box ticks it, and the rest of the row shows its details.
struct SweepLine: View {
    let model: AppModel
    let list: SweepModel
    let item: FoundItem

    private var name: String { DisplayText.escaped((item.path as NSString).lastPathComponent) }
    private var location: String { DisplayText.escaped(list.location(of: item)) }

    var body: some View {
        let isOpen = list.expanded == item.path
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { list.ticked.contains(item.path) },
                                     set: { _ in list.toggle(item.path) })) { Text(name) }
                    .toggleStyle(RowCheckboxStyle(boxOnly: true))
                    .disabled(list.isRemoving)
                Button { list.expanded = isOpen ? nil : item.path } label: { summary(isOpen: isOpen) }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides details" : "Shows details")
            }
            if isOpen { details }
        }
        .padding(.vertical, 3)
        .contextMenu { Button("Reveal in Finder") { SystemActions.reveal(item.path) } }
    }

    private func summary(isOpen: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.caption).foregroundStyle(Palette.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if let app = item.installedName {
                    Label("App is already installed (name match): \(DisplayText.escaped(app))",
                          systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(Palette.checkFirst)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Text(Format.bytes(item.bytes)).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                .font(.caption).foregroundStyle(Palette.secondary).frame(width: 10).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        let folder = (location as NSString).deletingLastPathComponent
        switch item.kind {
        case .related(let kind): return "\(kind.label) · \(folder)"
        case .installer: return "\(folder) · changed \(Format.age(item.modified))"
        }
    }

    private var details: some View {
        let guide = SweepGuide(item)
        return VStack(alignment: .leading, spacing: 8) {
            FactLine(title: "What it is", text: guide.what)
            FactLine(title: "If you remove it", text: guide.removal)
            FactLine(title: "What could be lost", text: guide.loses)
            if let shared = item.shared { FactLine(title: "May be shared", text: shared) }
            if let identifier = item.identifier {
                FactLine(title: "Identifier", text: DisplayText.escaped(identifier))
            }
            FactLine(title: "Location", text: location)
            Text(figures).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Ask \(model.ask.provider.label)") { model.askSweep(about: item) }
                    .disabled(!model.canAskSweep)
                Button("Reveal in Finder") { SystemActions.reveal(item.path) }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(.leading, 26)
        .padding(.bottom, 6)
    }

    private var figures: String {
        let created = item.created.map { "created \(Format.age($0)), " } ?? ""
        return "\(Format.bytes(item.bytes)), \(Format.count(item.files, "file")), \(created)"
            + "changed \(Format.age(item.modified))"
    }
}
