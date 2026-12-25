import DiskEngine
import SwiftUI

/// One suggestion. The box ticks it, and the rest of the row shows its details.
struct QuickCleanLine: View {
    let model: AppModel
    let row: QuickCleanRow

    private var quick: QuickCleanModel { model.quick }
    private var name: String { DisplayText.escaped(row.name) }

    var body: some View {
        let blocked = quick.blockedNote(row)
        let isOpen = quick.expanded == row.id
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { quick.isTicked(row) }, set: { _ in quick.toggle(row) })) { Text(name) }
                    .toggleStyle(RowCheckboxStyle(boxOnly: true))
                    .disabled(blocked != nil || quick.isRemoving)
                Button { quick.expanded = isOpen ? nil : row.id } label: { summary(blocked, isOpen: isOpen) }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides details" : "Shows details")
                if blocked != nil {
                    Button("Check Again") { quick.checkAgain() }
                        .controlSize(.small)
                        .accessibilityLabel("Check again whether \(name) is free")
                }
            }
            if isOpen { details }
        }
        .padding(.vertical, 3)
        .contextMenu { Button("Reveal in Finder") { SystemActions.reveal(row.id) } }
    }

    private func summary(_ blocked: String?, isOpen: Bool) -> some View {
        HStack(spacing: 8) {
            if let path = row.item.appPath { AppIcon(path: path, size: 28) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(row.guide.summary).font(.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let blocked {
                    Label(blocked, systemImage: "lock").font(.caption).foregroundStyle(Palette.checkFirst)
                }
            }
            Spacer(minLength: 6)
            Text(Format.bytes(row.item.bytes)).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                .font(.caption).foregroundStyle(Palette.secondary).frame(width: 10).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            fact("Made by", row.guide.madeBy)
            fact("If you remove it", row.guide.removal)
            fact("Cost", row.guide.cost)
            fact("What could be lost", row.guide.loses)
            fact("Location", DisplayText.escaped(row.location))
            Text("\(Format.bytes(row.item.bytes)), \(Format.count(row.item.fileCount, "file")), "
                 + "changed \(Format.age(row.item.modified))")
                .foregroundStyle(Palette.secondary)
            HStack(spacing: 8) {
                Button("Ask \(model.ask.provider.label)") { model.askQuick(about: row) }
                    .disabled(!model.canAskQuick)
                Button("Reveal in Finder") { SystemActions.reveal(row.id) }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(.leading, 26)
        .padding(.bottom, 6)
    }

    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Palette.secondary)
            Text(.init(text)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
