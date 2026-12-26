import DiskEngine
import SwiftUI

/// What the last move or undo did: each app, whether it moved, and why not.
struct OutcomeView: View {
    let app: AppModel
    let model: UninstallModel
    let outcome: UninstallOutcome

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(outcome.title).font(.system(size: 28, weight: .light))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail = outcome.detail { Text(detail).foregroundStyle(Palette.secondary) }
                buttons
                part("Not moved", outcome.lines.filter { $0.reason != nil })
                part("Moved to the Trash", outcome.lines.filter { $0.reason == nil })
                if !outcome.problems.isEmpty {
                    heading(outcome.restored ? "Not put back" : "Files that stayed")
                    ForEach(outcome.problems) { problem($0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Done") { model.dismissOutcome() }.buttonStyle(.appProminent)
            if !outcome.restored && outcome.movedSomething {
                Button("Undo") { Task { await model.undo() } }
                    .disabled(model.lastRemovedAt == nil || model.isRemoving)
                EmptyTrashButton(model: app)
            }
            if outcome.needsAutomation {
                Button("Open Automation Settings") { SystemActions.openAutomationSettings() }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func part(_ title: String, _ lines: [UninstallOutcome.Line]) -> some View {
        if !lines.isEmpty {
            heading("\(title) (\(lines.count))")
            ForEach(lines) { OutcomeLine(line: $0) }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).fontWeight(.semibold).padding(.top, 10).accessibilityAddTraits(.isHeader)
    }

    private func problem(_ problem: UninstallOutcome.Problem) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(DisplayText.escaped((problem.path as NSString).lastPathComponent))
                .lineLimit(1).truncationMode(.middle)
            Text(DisplayText.escaped(problem.reason))
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
        .contextMenu { Button("Show in Finder") { SystemActions.reveal(problem.path) } }
        .accessibilityElement(children: .combine)
    }
}

private struct OutcomeLine: View {
    let line: UninstallOutcome.Line

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: line.reason == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(line.reason == nil ? Palette.safe : Palette.checkFirst)
                .frame(width: 18)
                .accessibilityLabel(line.reason == nil ? "Moved" : "Not moved")
            AppIcon(path: line.iconPath, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(DisplayText.escaped(line.name)).lineLimit(1).truncationMode(.middle)
                Text(line.reason.map(DisplayText.escaped) ?? "With \(Format.count(line.files, "file"))")
                    .font(.caption).foregroundStyle(line.reason == nil ? Palette.secondary : Palette.checkFirst)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if line.reason == nil {
                Text(Format.bytes(line.bytes)).monospacedDigit().foregroundStyle(Palette.secondary).fixedSize()
            }
        }
        .padding(.vertical, 3)
        .contextMenu { Button("Show in Finder") { SystemActions.reveal(line.iconPath) } }
        .accessibilityElement(children: .combine)
    }
}
