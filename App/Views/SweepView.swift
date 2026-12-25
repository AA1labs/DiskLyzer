import DiskEngine
import SwiftUI

/// The Leftovers and Old Installers screens.
struct SweepView: View {
    let model: AppModel
    let list: SweepModel

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(Palette.separator)
            GeometryReader { window in
                HStack(spacing: 0) {
                    content
                    if list.chatOpen {
                        ChatResizeHandle(chat: model.chat, total: window.size.width)
                        chat.frame(width: min(model.chat.width,
                                              max(window.size.width - 520, ChatPane.widths.lowerBound)))
                    }
                }
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var chat: some View {
        ListChatColumn(
            model: model, title: model.sweepSubjectTitle,
            caption: "Sends names, locations from ~, sizes, dates and these labels. No file contents.",
            subject: ChatSubject.sweep(model),
            askAll: model.sweepRow == nil ? nil : { model.askSweep(about: nil) },
            lookInside: .constant(false))
    }

    private var content: some View {
        VStack(spacing: 0) {
            status
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let outcome = list.outcome { result(outcome) }
                    SweepList(model: model, list: list)
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            footer
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { model.showStart() } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Back")
                .disabled(list.isRemoving)
            BreadcrumbBar(steps: [
                .init(id: 0, title: AppModel.homeTitle) { model.showStart() },
                .init(id: 1, title: list.kind.title) {}
            ])
            .disabled(list.isRemoving)
            Spacer(minLength: 8)
            Button("Ask \(model.ask.provider.label)") { model.askSweep(about: nil) }
                .disabled(!model.canAskSweep)
                .accessibilityLabel("Ask \(model.ask.provider.label) about all items")
            Button { list.chatOpen.toggle() } label: { Image(systemName: "bubble.right") }
                .accessibilityLabel(list.chatOpen ? "Hide Chat" : "Show Chat")
                .help(list.chatOpen ? "Hide Chat" : "Show Chat")
        }
        .padding(.leading, 84)
        .padding(.trailing, 12)
        .frame(height: 38)
    }

    @ViewBuilder private var status: some View {
        if list.isFinding || list.wasStopped {
            VStack(alignment: .leading, spacing: 4) {
                if list.isFinding { searching } else { Text("Stopped. The list is incomplete.") }
            }
            .font(.callout)
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .frame(maxWidth: .infinity)
        }
    }

    private var searching: some View {
        let done = list.progress?.done ?? 0
        let total = list.progress?.total ?? 0
        return Group {
            HStack(spacing: 10) {
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total)).accessibilityLabel("Search progress")
                } else {
                    ProgressView().progressViewStyle(.linear).accessibilityLabel("Search progress")
                }
                Button("Stop") { list.stop() }.controlSize(.small).accessibilityLabel("Stop looking")
            }
            HStack {
                Text(count(done, total))
                Spacer()
                Text("\(Format.count(list.items.count, "item")), \(Format.bytes(list.foundBytes)) found so far")
            }
            .monospacedDigit()
        }
    }

    private func count(_ done: Int, _ total: Int) -> String {
        if total > 0 { return "Checking \(min(done + 1, total).formatted()) of \(total.formatted())" }
        if done > 0 { return "Looked at \(Format.count(done, "item"))" }
        return list.kind == .leftovers ? "Looking for installed apps" : "Looking"
    }

    private func result(_ outcome: SweepOutcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(outcome.title).font(.title2.weight(.light)).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if outcome.movedSomething {
                Text("Space is freed when you empty the Trash.").foregroundStyle(Palette.secondary)
            }
            if list.canUndo {
                HStack(spacing: 8) {
                    Button("Undo") { Task { await list.undo() } }
                    EmptyTrashButton(model: model)
                }
            }
            ForEach(outcome.problems) { problem in
                Label("\(DisplayText.escaped((problem.path as NSString).lastPathComponent)): "
                      + DisplayText.escaped(problem.reason), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.separator)
            HStack(spacing: 10) {
                Text("\(Format.count(list.ticked.count, "item")) ticked")
                    .monospacedDigit().foregroundStyle(Palette.secondary)
                if list.isRemoving { ProgressView().controlSize(.small).accessibilityLabel("Moving") }
                Spacer()
                Button("Check Again") { list.checkAgain() }.disabled(list.isRemoving || list.isFinding)
                Button(moveTitle) { Task { await list.moveToTrash() } }
                    .buttonStyle(.appProminent)
                    .disabled(!list.canMove || model.scanning != nil)
            }
            .padding(14)
        }
    }

    private var moveTitle: String {
        if list.ticked.isEmpty { return "Move to Trash" }
        return "Move \(list.ticked.count.formatted()) to Trash (\(Format.bytes(list.selectedBytes)))"
    }
}
