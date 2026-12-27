import DiskEngine
import SwiftUI

/// Asks before anything is deleted for good.
struct QuickCleanSheet: View {
    let quick: QuickCleanModel

    var body: some View {
        if let asked = quick.confirmation {
            let checked = QuickCleanKind.sections.dropFirst().filter { kind in
                asked.caches.contains { $0.kind == kind }
            }
            PermanentConfirm(
                question: "Permanently delete \(Format.count(asked.rows.count, "item")), "
                    + "\(Format.bytes(asked.bytes))?",
                confirm: { Task { await quick.confirm() } }, cancel: { quick.cancel() }) {
                    if let warning = asked.unknownAppWarning {
                        Text(warning).font(.callout).foregroundStyle(Palette.checkFirst)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    PageScroll {
                        VStack(alignment: .leading, spacing: 4) {
                            names(asked.safe)
                            ForEach(checked, id: \.self) { kind in
                                Label("Check first: \(kind.title.lowercased())",
                                      systemImage: Verdict.checkFirst.symbol)
                                    .font(.headline).padding(.top, 8)
                                Text(kind.explanation).font(.callout).foregroundStyle(Palette.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                names(asked.caches.filter { $0.kind == kind })
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(CGFloat(asked.rows.count) * 22 + CGFloat(checked.count) * 70, 260))
                }
                .padding(20)
                .frame(width: 480)
                .presentationBackground(Palette.sheet)
        }
    }

    private func names(_ rows: [QuickCleanRow]) -> some View {
        ForEach(rows) { row in
            HStack {
                Text(DisplayText.escaped(row.name)).lineLimit(1).truncationMode(.middle)
                Text(place(row)).font(.caption).foregroundStyle(Palette.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(Format.bytes(row.bytes)).monospacedDigit()
            }
        }
    }

    private func place(_ row: QuickCleanRow) -> String {
        row.items.count == 1 ? DisplayText.escaped(row.location())
            : Format.count(row.items.count, row.kind.itemNoun)
    }
}
