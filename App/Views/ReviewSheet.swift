import DiskEngine
import SwiftUI

struct ReviewSheet: View {
    let model: AppModel
    /// Confirm buttons wake late, so that a double click cannot pass through a confirmation.
    @State private var isArmed = false

    private var collector: CollectorModel { model.collector }
    private var summary: String {
        "\(Format.count(collector.reviewed.items.count, "item")), \(Format.bytes(collector.reviewed.totalBytes))"
    }

    private var isTall: Bool { collector.stage == .review || collector.stage == .results }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch collector.stage {
            case .review: review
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
        List(collector.reviewed.items) { item in
            ItemLine(item: item) { model.collector.drop(item.id) }
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        HStack {
            Button("Cancel", role: .cancel) { model.collector.close() }.keyboardShortcut(.cancelAction)
            Spacer()
            Button(role: .destructive) { model.collector.requestPermanent() } label: {
                Text("Delete Permanently...").foregroundStyle(Palette.destructive)
            }
            Button("Move to Trash") { Task { await model.moveReviewedToTrash() } }
                .buttonStyle(.appProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isArmed)
        }
    }

    @ViewBuilder private var confirmPermanent: some View {
        Label("This cannot be undone", systemImage: "exclamationmark.octagon")
            .font(.title2)
            .foregroundStyle(Palette.destructive)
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
                Text("Delete Permanently").foregroundStyle(Palette.destructive)
            }
            .disabled(!isArmed)
            Spacer()
            Button("Cancel", role: .cancel) { model.collector.back() }
                .buttonStyle(.appProminent)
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
                OptionalVerdictBadge(verdict: item.assessment?.verdict)
            }
            Spacer()
            Text(Format.bytes(item.bytes)).monospacedDigit()
            Button(action: remove) { Image(systemName: "xmark.circle") }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove from this review")
        }
    }
}

private struct ResultsList: View {
    let model: AppModel

    var body: some View {
        let results = model.collector.results
        let failed = results.filter { $0.error != nil }
        let done = results.filter { $0.error == nil }.map(\.item.id)
        let inTrash = done.contains { model.removal.records[$0]?.method == .trash }
        let restored = !done.isEmpty && done.allSatisfy { model.removal.records[$0] == nil }
        Text(title(results.count, failed: failed.count, inTrash: inTrash, restored: restored))
            .font(.title2.weight(.light))
        if model.collector.hasPartialFailure {
            Text("Some contents are already gone. Rescan to get correct sizes.").foregroundStyle(.orange)
        }
        List(results, id: \.item.id) { result in
            ResultLine(model: model, result: result).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        if inTrash { TrashReminder() }
        HStack {
            if inTrash {
                Button("Undo All") { Task { await model.undo(done) } }
                    .disabled(!done.contains(where: model.canUndo))
            }
            Spacer()
            if model.collector.hasPartialFailure {
                Button("Rescan") { model.rescan() }
            }
            Button("Done") { model.collector.close() }
                .buttonStyle(.appProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func title(_ count: Int, failed: Int, inTrash: Bool, restored: Bool) -> String {
        if failed > 0 { return "\(failed) of \(count) could not be removed" }
        if restored { return "Put back \(Format.count(count, "item"))" }
        return inTrash ? "Moved \(Format.count(count, "item")) to the Trash" : "Removed \(Format.count(count, "item"))"
    }
}

private struct ResultLine: View {
    let model: AppModel
    let result: RemovalResult

    var body: some View {
        let restored = result.error == nil && model.removal.records[result.item.id] == nil
        VStack(alignment: .leading) {
            Label(DisplayText.escaped(result.item.path),
                  systemImage: result.error != nil ? "xmark" : restored ? "arrow.uturn.backward" : "checkmark")
                .fixedSize(horizontal: false, vertical: true)
            if let error = result.error ?? model.removal.errors[result.item.id] {
                Text(DisplayText.escaped(error)).font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
