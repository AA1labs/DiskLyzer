import DiskEngine
import SwiftUI

/// Which answer the rows belong to.
struct RowContext {
    let model: AppModel
    let node: NodeID
    let turn: UUID
}

/// The row at one marker of an answer. A name the scan does not know shows nothing.
struct AnswerRow: View {
    let context: RowContext
    let index: Int
    /// The depth of the list the row is in, to line it up with the bullet's text.
    let depth: Int?

    var body: some View {
        if let turn = context.model.ask.turn(context.turn, about: context.node),
           let rows = turn.suggestions?.rows, rows.indices.contains(index), let item = rows[index] {
            SuggestionRow(model: context.model, item: item, turn: turn.id,
                          isFinished: !turn.isRunning && turn.error == nil)
                .padding(.leading, depth.map { CGFloat($0) * 20 + 20 } ?? 0)
        }
    }
}

private struct SuggestionRow: View {
    let model: AppModel
    let item: SuggestedItem
    let turn: UUID
    let isFinished: Bool

    private var name: String { DisplayText.escaped(item.name) }

    var body: some View {
        let state = model.rowState(item)
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    summary(state)
                    action(state)
                }
                VStack(alignment: .trailing, spacing: 2) {
                    summary(state)
                    action(state)
                }
            }
            note(state)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .contextMenu {
            if model.collector.contains(item.id) {
                Button("Remove from Review List") { model.collector.drop(item.id) }
            } else {
                Button("Add to Review List") { model.collect(item.id) }
                    .disabled(!isFinished || state != .available)
            }
            Button("Delete Permanently...") { model.reviewSuggestions([item.id]) }
                .disabled(!isFinished || state != .available)
        }
    }

    private func summary(_ state: RowState) -> some View {
        let verdict = model.snapshot?.info(item.id)?.assessment?.verdict ?? (state.isGone ? item.verdict : nil)
        let verdictTitle = verdict?.title ?? "Not recognised"
        return HStack(spacing: 6) {
            Image(systemName: verdict?.symbol ?? "questionmark.circle")
                .foregroundStyle(verdict?.tint ?? Palette.secondary)
                .accessibilityLabel(verdictTitle)
                .help(verdictTitle)
            VStack(alignment: .leading, spacing: 1) {
                Button { model.reveal(item.id) } label: {
                    Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .disabled(state.isGone)
                .accessibilityLabel("Show \(name)")
                .help("Show in the list and map")
                Text(item.path == "." ? "The folder asked about" : DisplayText.escaped(item.path))
                    .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(Format.bytes(model.snapshot?.info(item.id)?.bytes ?? item.bytes))
                .font(.callout).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
        }
        .opacity(state.isGone ? 0.5 : 1)
    }

    @ViewBuilder private func action(_ state: RowState) -> some View {
        switch state {
        case .available, .refused:
            Button { Task { await model.moveToTrash([item.id], turn: turn) } } label: {
                Label("Move to Trash", systemImage: "trash")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(!isFinished || state != .available)
            .accessibilityLabel("Move \(name) to Trash")
        case .working:
            ProgressView().controlSize(.small).accessibilityLabel("Working on \(name)")
        case .inTrash(let canUndo):
            HStack(spacing: 8) {
                Text("In Trash").font(.caption).foregroundStyle(Palette.secondary)
                Button("Undo") { Task { await model.undo([item.id]) } }
                    .controlSize(.small)
                    .disabled(!isFinished || !canUndo)
                    .accessibilityLabel("Undo moving \(name) to Trash")
            }
            .fixedSize()
        case .deleted: Text("Deleted").font(.caption).foregroundStyle(Palette.secondary)
        case .removed: Text("Removed").font(.caption).foregroundStyle(Palette.secondary)
        }
    }

    @ViewBuilder private func note(_ state: RowState) -> some View {
        if case .refused(let reason) = state {
            Text(reason).font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let error = model.removal.errors[item.id] {
            Label(DisplayText.escaped(error), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What follows an answer: what was not found, the button for all rows, and the reminder.
struct AnswerFooter: View {
    let model: AppModel
    let turn: Turn

    var body: some View {
        if let list = turn.suggestions {
            VStack(alignment: .leading, spacing: 6) {
                if list.missing > 0 {
                    Text("\(Format.count(list.missing, "suggestion")) \(list.missing == 1 ? "was" : "were") "
                         + "not found in this scan.")
                        .font(.caption).foregroundStyle(Palette.secondary)
                }
                all(list.items)
                if model.removal.reminder == .turn(turn.id) { TrashReminder() }
            }
        }
    }

    @ViewBuilder private func all(_ items: [SuggestedItem]) -> some View {
        let removable = model.removable(items)
        let restorable = items.map(\.id).filter(model.canUndo)
        if removable.count >= 2 {
            Button("Move All to Trash (\(Format.bytes(model.removableBytes(removable))))") {
                Task { await model.moveToTrash(removable.map(\.id), turn: turn.id) }
            }
            .buttonStyle(.appProminent)
        } else if removable.isEmpty && items.count >= 2 && !restorable.isEmpty {
            Button("Undo All") { Task { await model.undo(items.map(\.id)) } }
        }
    }
}

struct TrashReminder: View {
    var body: some View {
        Text("Space is freed when you empty the Trash.").font(.caption).foregroundStyle(Palette.secondary)
    }
}
