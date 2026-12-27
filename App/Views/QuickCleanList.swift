import DiskEngine
import SwiftUI

/// A section for each kind, what macOS manages, and what is not offered.
struct QuickCleanList: View {
    static let lockedLine = "macOS looks after these. DiskLyzer does not remove them."

    let model: AppModel
    private var quick: QuickCleanModel { model.quick }
    @State private var showsSkipped = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(QuickCleanKind.sections, id: \.self) { section($0) }
            locked
            leftOut
            skipped
            access
            trash
        }
    }

    @ViewBuilder private func section(_ kind: QuickCleanKind) -> some View {
        let rows = quick.rows(kind)
        if kind == .tool || !rows.isEmpty {
            heading(kind, rows: rows).padding(.top, kind == .tool ? 0 : 14)
            Text(kind.explanation).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if rows.isEmpty && !quick.isFinding {
                Text("Nothing to clean here.").foregroundStyle(Palette.secondary)
            }
            if quick.selectable(kind).count > 1 {
                SelectAllBox(state: quick.tickState(kind)) { quick.toggleAll(kind) }
                    .disabled(quick.isFinding || quick.isRemoving)
            }
            ForEach(rows) { QuickCleanLine(model: model, row: $0) }
        }
    }

    private func heading(_ kind: QuickCleanKind, rows: [QuickCleanRow]) -> some View {
        HStack(spacing: 8) {
            VerdictSwatch(verdict: kind.verdict).accessibilityHidden(true)
            Text(kind.title).font(.title3.weight(.semibold))
            Text(kind.verdict.title).font(.caption).foregroundStyle(Palette.secondary)
            Spacer(minLength: 6)
            if !rows.isEmpty {
                Text(Format.bytes(rows.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var locked: some View {
        @Bindable var quick = model.quick
        let rows = quick.lockedRows
        if !rows.isEmpty {
            DisclosureGroup(isExpanded: $quick.showsLocked) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.lockedLine).font(.callout).foregroundStyle(Palette.secondary)
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            QuickCleanIcon(row: row)
                            Text(DisplayText.escaped(row.name)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            QuickCleanSize(row: row)
                        }
                    }
                }
                .padding(.top, 6)
            } label: {
                HStack {
                    Text("Managed by macOS").font(.title3.weight(.semibold))
                    Spacer(minLength: 6)
                    Text(Format.bytes(rows.reduce(0) { $0 + $1.bytes })).monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.top, 14)
        }
    }

    @ViewBuilder private var leftOut: some View {
        let left = quick.leftOut
        if left.count > 0 {
            Text("Other caches not listed: \(left.count) under 10 MB, \(Format.bytes(left.bytes)) together.")
                .font(.caption).foregroundStyle(Palette.secondary).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var skipped: some View {
        if !quick.skipped.isEmpty {
            DisclosureGroup("\(Format.count(quick.skipped.count, "place")) skipped", isExpanded: $showsSkipped) {
                ForEach(quick.skipped, id: \.path) { place in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DisplayText.escaped(place.path)).lineLimit(1).truncationMode(.middle)
                        Text(place.reason).font(.caption).foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var access: some View {
        if quick.lacksFullDiskAccess && !quick.isFinding {
            HStack {
                Text("Allow Full Disk Access to include sandboxed apps.").foregroundStyle(Palette.secondary)
                Button("Settings") { SystemActions.openFullDiskAccessSettings() }
                    .buttonStyle(LinkStyle())
                    .accessibilityLabel("Open Full Disk Access Settings")
            }
            .font(.callout)
            .padding(.top, 8)
        }
    }

    private var trash: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Palette.separator)
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trash: \(trashSize)").monospacedDigit()
                    Text(EmptyTrashSheet.otherDrives).font(.caption).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Button("Open Trash") { quick.openTrash() }
                EmptyTrashButton(model: model)
            }
        }
        .padding(.top, 12)
    }

    private var trashSize: String {
        switch quick.trash {
        case .looking: "looking"
        case .known(let bytes): Format.bytes(bytes)
        case .unknown: "size unknown"
        }
    }
}
