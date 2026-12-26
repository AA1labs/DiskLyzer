import SwiftUI

/// Leftovers grouped by app, or installers in one list by size.
struct SweepList: View {
    let model: AppModel
    let list: SweepModel

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            explanation
            if !list.unreadable.isEmpty { failure }
            if list.items.isEmpty && !list.isFinding {
                if list.unreadable.isEmpty { empty }
            } else if list.kind == .installers {
                selectAll(shared: false)
                ForEach(list.rows) { SweepLine(model: model, list: list, item: $0) }
            } else {
                leftovers
            }
            notes
        }
    }

    private var explanation: some View {
        Text(list.kind == .leftovers
             ? "Files named after apps that were not found on this Mac. An app on a drive that is not "
               + "connected can look deleted, so check before removing."
             : "Installers and disk images in Downloads and Desktop. A disk image may hold personal files.")
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var leftovers: some View {
        let groups = list.groups
        let alone = groups.filter { $0.shared == nil }
        let shared = groups.filter { $0.shared != nil }
        if !alone.isEmpty {
            heading("Not found on this Mac")
            selectAll(shared: false)
            ForEach(alone) { group($0) }
        }
        if !shared.isEmpty {
            heading("Check first: may be shared")
            Text("Something installed may use these too, so look through them before you tick them.")
                .font(.callout).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            selectAll(shared: true)
            ForEach(shared) { group($0) }
        }
    }

    @ViewBuilder private func selectAll(shared: Bool) -> some View {
        if list.selectable(shared: shared).count > 1 {
            SelectAllBox(state: list.tickState(shared: shared)) { list.toggleAll(shared: shared) }
                .disabled(list.isFinding || list.isRemoving)
        }
    }

    private func heading(_ title: String) -> some View {
        HStack(spacing: 8) {
            VerdictSwatch(verdict: .checkFirst).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func group(_ group: SweepGroup) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { list.isTicked(group) }, set: { _ in list.toggle(group) })) {
                Text("All files of \(DisplayText.escaped(group.name))")
            }
            .toggleStyle(RowCheckboxStyle(boxOnly: true))
            .disabled(list.isRemoving)
            VStack(alignment: .leading, spacing: 1) {
                Text(DisplayText.escaped(group.name)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(DisplayText.escaped(group.id)).font(.caption).foregroundStyle(Palette.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Text(Format.bytes(group.bytes)).monospacedDigit().fixedSize()
        }
        .padding(.top, 8)
        ForEach(group.items) { item in
            SweepLine(model: model, list: list, item: item).padding(.leading, 26)
        }
    }

    private var failure: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Could not read: \(list.unreadable.map(DisplayText.escaped).joined(separator: ", ")). "
                  + "The list is incomplete.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            Button("Open Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
                .controlSize(.small)
        }
        .padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.circle").font(.system(size: 30, weight: .light)).accessibilityHidden(true)
            Text(emptyTitle).font(.title3.weight(.light))
            Button("Check Again") { list.checkAgain() }.disabled(list.isRemoving)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private var emptyTitle: String {
        if list.wasStopped { return "Stopped before anything was found." }
        return list.kind == .leftovers ? "No leftovers found." : "No installers in Downloads or Desktop."
    }

    @ViewBuilder private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            if list.plainNames > 0 {
                Text("Left out, as their names are not app identifiers: \(list.plainNames).")
            }
            ForEach(Array(list.notes.enumerated()), id: \.offset) { _, note in
                Label(DisplayText.escaped(note), systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
        .foregroundStyle(Palette.secondary)
        .padding(.top, 10)
    }
}
