import DiskEngine
import SwiftUI

/// The safe caches, the app caches to check first, and what is not offered.
struct QuickCleanList: View {
    static let cacheWarning = "Apps usually make these again, but some may sign you out or lose offline downloads."

    let model: AppModel
    private var quick: QuickCleanModel { model.quick }
    @State private var showsSkipped = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            heading("Safe", verdict: .safe)
            Text("Tools make these again when they need them.").foregroundStyle(Palette.secondary)
            if quick.safeRows.isEmpty && !quick.isFinding {
                Text("Nothing to clean here.").foregroundStyle(Palette.secondary)
            }
            selectAll(appCaches: false)
            ForEach(quick.safeRows) { QuickCleanLine(model: model, row: $0) }
            if !quick.cacheRows.isEmpty {
                heading("Check first: app caches", verdict: .checkFirst).padding(.top, 14)
                Text(Self.cacheWarning).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                selectAll(appCaches: true)
                ForEach(quick.cacheRows) { QuickCleanLine(model: model, row: $0) }
            }
            leftOut
            skipped
            trash
        }
    }

    @ViewBuilder private func selectAll(appCaches: Bool) -> some View {
        if quick.selectable(appCaches: appCaches).count > 1 {
            SelectAllBox(state: quick.tickState(appCaches: appCaches)) { quick.toggleAll(appCaches: appCaches) }
                .disabled(quick.isFinding || quick.isRemoving)
        }
    }

    private func heading(_ title: String, verdict: Verdict) -> some View {
        HStack(spacing: 8) {
            VerdictSwatch(verdict: verdict).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var leftOut: some View {
        let left = quick.leftOut
        if left.unidentified + left.small > 0 {
            Text("Other app caches not listed: \(left.unidentified) with no known app, \(left.small) under 10 MB.")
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
