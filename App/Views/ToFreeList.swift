import DiskEngine
import SwiftUI

/// The "To free" tab: how much could go, what is safe, and what to check first.
extension ItemListView {
    @ViewBuilder var toFree: some View {
        let safe = model.problemRows(.safe)
        let check = model.problemRows(.checkFirst)
        let undo = model.safeToUndo
        if safe.isEmpty && check.isEmpty && undo.isEmpty {
            nothingFlagged.modifier(PlainRow())
        } else {
            summary.modifier(PlainRow())
            if !safe.isEmpty || !undo.isEmpty {
                safeHeader(undo: undo).modifier(PlainRow())
                problemList(safe)
            }
            if !check.isEmpty {
                sectionTitle("Check first", model.map.freeable.check)
                    .padding(.top, 14)
                    .modifier(PlainRow())
                problemList(check)
            }
        }
    }

    private var nothingFlagged: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let verdict = model.map.inherited {
                Text("This folder is inside one that is flagged \(verdict.title). Go up to remove it as a whole.")
            } else {
                Text("Nothing is flagged here.")
            }
            Button("Show All Folders") { model.tab = .all }
        }
        .foregroundStyle(Palette.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }

    private var summary: some View {
        let freeable = model.map.freeable
        let parts = [freeable.safe > 0 ? "\(Format.bytes(freeable.safe)) safe" : nil,
                     freeable.check > 0 ? "\(Format.bytes(freeable.check)) to check" : nil]
        return VStack(alignment: .leading, spacing: 2) {
            Text(freeable.total > 0 ? "You could free \(Format.bytes(freeable.total))" : "Nothing left to free here")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(parts.compactMap { $0 }.joined(separator: ", "))
                .foregroundStyle(Palette.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    private func sectionTitle(_ title: String, _ bytes: UInt64) -> some View {
        Text("\(title), \(Format.bytes(bytes))")
            .font(.headline)
            .monospacedDigit()
            .accessibilityAddTraits(.isHeader)
    }

    private func safeHeader(undo: [NodeID]) -> some View {
        let movable = model.safeToMove
        return VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    sectionTitle("Safe", model.map.freeable.safe)
                    Spacer(minLength: 8)
                    safeButtons(movable: movable, undo: undo)
                }
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("Safe", model.map.freeable.safe)
                    safeButtons(movable: movable, undo: undo)
                }
            }
            if !undo.isEmpty { TrashReminder() }
        }
    }

    private func safeButtons(movable: [NodeID], undo: [NodeID]) -> some View {
        HStack(spacing: 8) {
            if !movable.isEmpty {
                Button("Move All to Trash") { Task { await model.moveAllSafe() } }
                    .buttonStyle(.appProminent)
                    .accessibilityLabel("Move all safe items to Trash")
            }
            if !undo.isEmpty {
                Button("Undo All") { Task { await model.undoAllSafe() } }
                    .accessibilityLabel("Undo moving all safe items to Trash")
            }
        }
        .disabled(model.collector.stage != .idle)
        .fixedSize()
    }

    private func problemList(_ rows: [NodeInfo]) -> some View {
        ForEach(rows) { info in
            problemSummary(info)
                .modifier(ItemRow(model: model, id: info.id))
            // A row of its own, so that the selection colours the header and not the details.
            if let expanded = model.expandedProblem, expanded.item.id == info.id {
                ProblemDetail(model: model, problem: expanded)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
            } else if let note = model.removalNote(info) {
                Label(DisplayText.escaped(note), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 18)
                    .modifier(PlainRow())
            }
        }
    }

    private func problemSummary(_ info: NodeInfo) -> some View {
        let kind = info.assessment?.category?.label ?? "Folder"
        let location = model.map.locations[info.id].map { " · " + DisplayText.escaped($0) } ?? ""
        return row(info, verdict: info.flaggedVerdict, detail: kind + location, showsBadge: false)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { pointer.header = info.id }
                else if pointer.header == info.id { pointer.header = nil }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Show or hide details") {
                if model.selection == info.id { model.toggleProblem(info.id) } else { model.selection = info.id }
            }
    }
}

/// A row that is no item and cannot be selected.
private struct PlainRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
    }
}
