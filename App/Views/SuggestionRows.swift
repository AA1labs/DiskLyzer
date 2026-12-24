import DiskEngine
import DiskInsight
import SwiftUI

/// The folders an answer proposed, shown with what the scan knows about them.
struct SuggestionRows: View {
    let model: AppModel
    let provider: Provider
    let list: SuggestionList

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Suggested by \(provider.label)").font(.headline)
            if !list.items.isEmpty {
                VStack(spacing: 0) {
                    ForEach(list.items) { item in
                        Divider()
                        SuggestionRow(model: model, item: item).padding(.vertical, 8)
                    }
                    Divider()
                }
            }
            if list.missing > 0 {
                Text("\(Format.count(list.missing, "suggestion")) \(list.missing == 1 ? "was" : "were") "
                     + "not found in this scan.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            reviewAll
        }
    }

    @ViewBuilder private var reviewAll: some View {
        let removable = model.removable(list.items)
        if removable.count >= 2 {
            Button("Review All... (\(Format.bytes(model.removableBytes(removable))))") {
                model.reviewSuggestions(removable.map(\.id))
            }
        }
    }
}

private struct SuggestionRow: View {
    let model: AppModel
    let item: SuggestedItem

    var body: some View {
        let state = model.state(of: item)
        let name = DisplayText.escaped(item.name)
        VStack(alignment: .leading, spacing: 4) {
            title(name, state: state)
            Text(item.path == "." ? "The folder asked about" : DisplayText.escaped(item.path))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Text("AI: \(DisplayText.escaped(item.reason))")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                OptionalVerdictBadge(verdict: model.snapshot?.info(item.id)?.assessment?.verdict
                    ?? (state.isGone ? item.verdict : nil))
                Spacer(minLength: 0)
                action(name, state: state)
            }
            note(state)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Add to Collector") { model.collect(item.id) }
                .disabled(!model.removable([item]).contains { $0.id == item.id })
        }
    }

    private func title(_ name: String, state: SuggestionState) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { model.reveal(item.id) } label: {
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .disabled(state.isGone)
            .accessibilityLabel("Show \(name)")
            .help("Show in the list and map")
            Spacer(minLength: 0)
            Text(Format.bytes(model.snapshot?.info(item.id)?.bytes ?? item.bytes))
                .monospacedDigit().foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func action(_ name: String, state: SuggestionState) -> some View {
        switch state {
        case .trashed: Label("Moved to Trash", systemImage: "trash").font(.caption)
        case .deleted: Label("Deleted", systemImage: "checkmark").font(.caption)
        case .removed: Label("Removed", systemImage: "minus.circle").font(.caption)
        case .available, .failed, .refused:
            Button("Delete...") { model.reviewSuggestions([item.id]) }
                .controlSize(.small)
                .disabled(!model.removable([item]).contains { $0.id == item.id })
                .accessibilityLabel("Delete \(name)")
        }
    }

    @ViewBuilder private func note(_ state: SuggestionState) -> some View {
        switch state {
        case .refused(let reason):
            Text(reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .failed(let error):
            Label(DisplayText.escaped(error), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        default: EmptyView()
        }
    }
}
