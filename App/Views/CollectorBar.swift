import DiskEngine
import SwiftUI

/// The Review List under the map, which items can be dropped on.
struct CollectorBar: View {
    let model: AppModel
    @State private var isTargeted = false

    var body: some View {
        let collector = model.collector
        VStack(alignment: .leading, spacing: 4) {
            if !model.isComplete {
                Label("Review List: \(AppModel.unavailableReason)", systemImage: "text.badge.plus")
                    .foregroundStyle(Palette.secondary)
            } else if collector.collection.items.isEmpty {
                Label("Review List is empty", systemImage: "text.badge.plus")
                    .foregroundStyle(isTargeted ? Palette.text : Palette.secondary)
            } else {
                filled
            }
            if let refusal = collector.refusal {
                Label(refusal, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Divider().overlay(Palette.separator) }
        .overlay { if isTargeted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) } }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { texts, _ in
            let ids = model.isComplete ? texts.compactMap(DragPayload.node) : []
            ids.forEach(model.collect)
            return !ids.isEmpty
        } isTargeted: { isTargeted = $0 && model.isComplete }
        .help(model.isComplete ? "" : AppModel.unavailableReason)
        .task(id: collector.refusal) {
            guard collector.refusal != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { model.collector.clearRefusal() }
        }
    }

    private var filled: some View {
        let collection = model.collector.collection
        let summary = "\(Format.count(collection.items.count, "item")) · \(Format.bytes(collection.totalBytes))"
        return HStack(spacing: 10) {
            Label(summary, systemImage: "checklist")
                .foregroundStyle(isTargeted ? Color.accentColor : Color.primary)
                .accessibilityLabel("Review List: \(summary)")
            Spacer()
            Button("Clear") { model.collector.clear() }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondary)
                .accessibilityLabel("Clear Review List")
            Button("Review...") { model.openReview() }
                .buttonStyle(.appProminent)
        }
    }
}
