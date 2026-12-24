import DiskEngine
import SwiftUI

/// The drop target at the bottom of the map.
struct CollectorBar: View {
    let model: AppModel
    @State private var isTargeted = false

    var body: some View {
        let collector = model.collector
        HStack(spacing: 14) {
            target
            VStack(alignment: .leading, spacing: 2) {
                if collector.collection.items.isEmpty {
                    Text("Drag and drop files here to collect them").foregroundStyle(.secondary)
                } else {
                    Text("Collected: \(Format.count(collector.collection.items.count, "item")), "
                         + Format.bytes(collector.collection.totalBytes))
                        .font(.title3.weight(.light))
                }
                if !model.isComplete {
                    Text(CollectRefusal.scanInProgress.errorDescription ?? "").font(.caption).foregroundStyle(.secondary)
                } else if let refusal = collector.refusal {
                    Label(refusal, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if !collector.collection.items.isEmpty {
                Button("Review") { model.collector.openReview() }
                    .controlSize(.large)
            }
        }
        .padding(14)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { texts, _ in
            let ids = texts.compactMap(DragPayload.node)
            ids.forEach(model.collect)
            return !ids.isEmpty
        } isTargeted: { isTargeted = $0 }
        .task(id: collector.refusal) {
            guard collector.refusal != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { model.collector.clearRefusal() }
        }
    }

    private var target: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1.5).frame(width: 46, height: 46)
            Circle().stroke(Color.secondary.opacity(0.7), lineWidth: 1.5).frame(width: 30, height: 30)
            Circle().fill(isTargeted ? Color.accentColor : Color.secondary).frame(width: 14, height: 14)
        }
        .scaleEffect(isTargeted ? 1.15 : 1)
        .accessibilityHidden(true)
    }
}
