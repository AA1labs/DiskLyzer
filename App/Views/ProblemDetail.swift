import DiskEngine
import DiskInsight
import SwiftUI

/// Why a flagged folder is listed, from the app's own rules, and what can be done with it.
struct ProblemDetail: View {
    let model: AppModel
    let problem: ExpandedProblem

    private var info: NodeInfo { problem.info }
    private var name: String { DisplayText.escaped(info.name) }

    var body: some View {
        let state = model.rowState(problem.item)
        VStack(alignment: .leading, spacing: 8) {
            if let assessment = info.assessment {
                fact("Why it is listed", [assessment.category?.label, assessment.reason]
                    .compactMap { $0 }.joined(separator: ": "))
                fact(assessment.verdict.title, assessment.verdict.meaning)
                if let remedy = assessment.remedy { fact("If you remove it", remedy + ".") }
            }
            fact("Location", problem.location.map(DisplayText.escaped) ?? "Path cannot be shown exactly")
            Text("\(Format.bytes(info.bytes)), \(Format.count(info.fileCount, "file")), "
                 + "changed \(Format.age(info.modified))")
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions(state)
            note(state)
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(.leading, 18)
        .padding(.bottom, 6)
    }

    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Palette.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func actions(_ state: RowState) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons(state) }
            VStack(alignment: .leading, spacing: 6) { buttons(state) }
        }
        .controlSize(.small)
    }

    @ViewBuilder private func buttons(_ state: RowState) -> some View {
        Button("Analyze with \(model.ask.provider.label)") { model.analyze(info.id) }
            .disabled(model.ask.isRunning || state.isGone)
            .fixedSize()
        removal(state)
        Button("Show in Chart") { model.showInChart(info.id) }
            .disabled(state.isGone)
            .fixedSize()
    }

    @ViewBuilder private func removal(_ state: RowState) -> some View {
        switch state {
        case .available:
            Button("Move to Trash") { Task { await model.moveToTrash([info.id]) } }
                .accessibilityLabel("Move \(name) to Trash")
                .fixedSize()
        case .working:
            ProgressView().controlSize(.small).accessibilityLabel("Working on \(name)")
        case .inTrash(let canUndo):
            Button("Undo") { Task { await model.undo([info.id]) } }
                .disabled(!canUndo)
                .accessibilityLabel("Undo moving \(name) to Trash")
                .fixedSize()
        case .refused, .deleted, .removed:
            EmptyView()
        }
    }

    @ViewBuilder private func note(_ state: RowState) -> some View {
        if case .refused(let reason) = state {
            Text(reason).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let error = model.removal.errors[info.id] {
            Label(DisplayText.escaped(error), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else if case .inTrash = state {
            TrashReminder()
        }
    }
}
