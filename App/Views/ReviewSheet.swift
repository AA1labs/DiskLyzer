import DiskEngine
import SwiftUI

struct ReviewSheet: View {
    let model: AppModel
    /// Confirm buttons wake late, so that a double click cannot pass through a confirmation.
    @State private var isArmed = false

    private var collector: CollectorModel { model.collector }
    private var summary: String {
        "\(Format.count(collector.collection.items.count, "item")), \(Format.bytes(collector.collection.totalBytes))"
    }

    private var isTall: Bool { collector.stage == .review || collector.stage == .results }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch collector.stage {
            case .review: review
            case .confirmTrash: confirmTrash
            case .confirmPermanent: confirmPermanent
            case .removing: ProgressView("Removing...").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .results: ResultsList(model: model)
            case .idle: EmptyView()
            }
        }
        .padding(20)
        // Lists need a height; confirmations take their content's.
        .frame(width: 640, height: isTall ? 420 : nil)
        .presentationBackground(Palette.sheet)
        .interactiveDismissDisabled(collector.stage == .removing)
        .task(id: collector.stage) {
            isArmed = false
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isArmed = true }
        }
    }

    @ViewBuilder private var review: some View {
        Text("Review \(summary)").font(.title2.weight(.light))
        List(collector.collection.items) { item in
            ItemLine(item: item) { model.collector.drop(item.id) }
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        HStack {
            Button("Cancel", role: .cancel) { model.collector.close() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("Delete Permanently...", role: .destructive) { model.collector.request(.permanent) }
            Button("Move to Trash") { model.collector.request(.trash) }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var confirmTrash: some View {
        Text("Move \(summary) to the Trash?").font(.title2.weight(.light))
        Text("Disk space returns only after you empty the Trash.").foregroundStyle(.secondary)
        HStack {
            Spacer()
            Button("Cancel", role: .cancel) { model.collector.back() }.keyboardShortcut(.cancelAction)
            Button("Move to Trash") { remove() }
                .keyboardShortcut(.defaultAction)
                .disabled(!isArmed)
        }
    }

    @ViewBuilder private var confirmPermanent: some View {
        Label("This cannot be undone", systemImage: "exclamationmark.octagon")
            .font(.title2)
            .foregroundStyle(.red)
        Text("Permanently delete \(summary)?").font(.title3.weight(.light))
        if collector.checkFirstCount > 0 {
            Label("\(Format.count(collector.checkFirstCount, "item")) marked Check first",
                  systemImage: Verdict.checkFirst.symbol)
        }
        if collector.unrecognisedCount > 0 {
            Label("\(Format.count(collector.unrecognisedCount, "item")) Not recognised",
                  systemImage: "questionmark.circle")
        }
        HStack {
            // No shortcut on purpose: Return must never delete. It also sits away from the
            // button that opened this step.
            Button(role: .destructive) { remove() } label: {
                Text("Delete Permanently").foregroundStyle(.red)
            }
            .disabled(!isArmed)
            Spacer()
            Button("Cancel", role: .cancel) { model.collector.back() }
                .keyboardShortcut(.defaultAction)
        }
        // Escape cancels too.
        .background {
            Button("Cancel") { model.collector.back() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func remove() {
        Task { await model.confirmRemoval() }
    }
}

private struct ItemLine: View {
    let item: CollectedItem
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DisplayText.escaped(item.path)).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let verdict = item.assessment?.verdict {
                    VerdictBadge(verdict: verdict)
                } else {
                    Label("Not recognised", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.yellow)
                }
            }
            Spacer()
            Text(Format.bytes(item.bytes)).monospacedDigit()
            Button(action: remove) { Image(systemName: "xmark.circle") }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove from collector")
        }
    }
}

private struct ResultsList: View {
    let model: AppModel

    var body: some View {
        let results = model.collector.results
        let failed = results.filter { $0.error != nil }
        Text(failed.isEmpty ? "Removed \(Format.count(results.count, "item"))"
             : "\(failed.count) of \(results.count) could not be removed")
            .font(.title2.weight(.light))
        if model.collector.hasPartialFailure {
            Text("Some contents are already gone. Rescan to get correct sizes.").foregroundStyle(.orange)
        }
        List(results, id: \.item.id) { result in
            VStack(alignment: .leading) {
                Label(DisplayText.escaped(result.item.path), systemImage: result.error == nil ? "checkmark" : "xmark")
                    .fixedSize(horizontal: false, vertical: true)
                if let error = result.error {
                    Text(DisplayText.escaped(error)).font(.caption).foregroundStyle(.orange)
                }
            }
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        HStack {
            Spacer()
            if model.collector.hasPartialFailure {
                Button("Rescan") { model.rescan() }
            }
            Button("Done") { model.collector.close() }.keyboardShortcut(.defaultAction)
        }
    }
}
