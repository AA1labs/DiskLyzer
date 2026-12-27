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
        .contextMenu { Button("Reveal in Finder") { SystemActions.reveal(row.folders) } }
    }

    private func summary(_ blocked: String?, isOpen: Bool) -> some View {
        HStack(spacing: 8) {
            QuickCleanIcon(row: row)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Text(row.guide.summary).font(.caption).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Where the summary is not that sentence already.
                if !row.isIdentified && row.guide.summary != QuickCleanRow.unknownWarning {
                    Text(QuickCleanRow.unknownWarning).font(.caption).foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let blocked {
                    Label(blocked, systemImage: "lock").font(.caption).foregroundStyle(Palette.checkFirst)
                }
            }
            Spacer(minLength: 6)
            QuickCleanSize(row: row)
            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                .font(.caption).foregroundStyle(Palette.secondary).frame(width: 10).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            FactLine(title: "Made by", text: row.guide.madeBy, isMarkdown: true)
            FactLine(title: "If you remove it", text: row.guide.removal, isMarkdown: true)
            FactLine(title: "Cost", text: row.guide.cost, isMarkdown: true)
            FactLine(title: "What could be lost", text: row.guide.loses, isMarkdown: true)
            FactLine(title: "Location", text: row.location().split(separator: "\n")
                .map { DisplayText.escaped(String($0)) }.joined(separator: "\n"))
            Text("\(Format.bytes(row.bytes)), \(Format.count(row.fileCount, "file")), "
                 + "changed \(Format.age(row.modified))")
                .foregroundStyle(Palette.secondary)
            HStack(spacing: 8) {
                Button("Ask \(model.ask.provider.label)") { model.askQuick(about: row) }
                    .disabled(!model.canAskQuick)
                Button("Reveal in Finder") { SystemActions.reveal(row.folders) }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(.leading, 26)
        .padding(.bottom, 6)
    }
}

/// The app's icon where it is known, and otherwise a symbol for the kind.
struct QuickCleanIcon: View {
    let row: QuickCleanRow

    var body: some View {
        if let path = row.appPath {
            AppIcon(path: path, size: 28)
        } else {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(Palette.secondary)
                .frame(width: 28, height: 28).accessibilityHidden(true)
        }
    }

    private var symbol: String {
        if row.lock != nil { return "gearshape" }
        return switch row.kind {
        case .tool: "hammer"
        case .webCache: "globe"
        case .appCache: "shippingbox"
        case .log: "doc.text"
        }
    }
}

/// The size, and how many files it is.
struct QuickCleanSize: View {
    let row: QuickCleanRow

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(Format.bytes(row.bytes)).monospacedDigit()
            Text(Format.count(row.fileCount, "file")).font(.caption).monospacedDigit()
        }
        .foregroundStyle(Palette.secondary)
        .fixedSize()
    }
}
