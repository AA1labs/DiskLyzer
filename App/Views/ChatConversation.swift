import AppKit
import DiskEngine
import DiskInsight
import SwiftUI

/// The questions and answers about one subject, following new text while the reader is at the bottom.
struct ChatConversation: View {
    let model: AppModel
    let subject: ChatSubject
    let lookInside: Bool
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var following = true

    private var turns: [Turn] { model.ask.turns[subject.node] ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if turns.isEmpty {
                    quickQuestions
                    if subject.canEditQuestions {
                        Button("Edit Questions...") { model.questions.isEditing = true }
                            .buttonStyle(LinkStyle())
                            .font(.callout)
                    }
                }
                ForEach(turns) { TurnView(model: model, node: subject.node, turn: $0) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: ScrollState.self) { geometry in
            ScrollState(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                        content: geometry.contentSize.height, container: geometry.containerSize.height)
        } action: { old, new in
            following = ScrollState.following(following, from: old, to: new)
            if following && (new.content != old.content || new.container != old.container) {
                position.scrollTo(edge: .bottom)
            }
        }
        .onChange(of: turns.count) {
            following = true
            position.scrollTo(edge: .bottom)
        }
    }

    private var quickQuestions: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(subject.questions, id: \.self) { quick in
                Button { subject.ask(quick, lookInside: lookInside) } label: {
                    Text(quick).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .controlSize(.large)
        .disabled(model.ask.isRunning || subject.unavailable != nil)
        .help(subject.unavailable ?? "")
    }
}

private struct TurnView: View {
    let model: AppModel
    let node: NodeID
    let turn: Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            question
            if let opinion = turn.opinion {
                Text("AI opinion from \(turn.provider.label): \(Self.title(opinion))")
                    .font(.caption).foregroundStyle(Palette.secondary)
            }
            let answer = turn.shownAnswer
            let segments = turn.shownSegments
            let hasContent = !answer.isEmpty || segments.contains { if case .item = $0 { true } else { false } }
            if hasContent {
                MarkdownView(segments: segments, rows: RowContext(model: model, node: node, turn: turn.id))
                    .equatable()
            }
            if turn.isRunning && !hasContent { ProgressView().controlSize(.small) }
            if let error = turn.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
                    .textSelection(.enabled)
            }
            if !turn.isRunning && !answer.isEmpty { CopyButton(text: answer) }
            if !turn.isRunning && turn.error == nil { AnswerFooter(model: model, turn: turn) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var question: some View {
        Text(turn.question)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Palette.bubble, in: RoundedRectangle(cornerRadius: 10))
            .padding(.leading, 40)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private static func title(_ opinion: AIOpinion) -> String {
        switch opinion {
        case .safe: "Safe"
        case .checkFirst: "Check first"
        case .keep: "Keep"
        case .unsure: "Unsure"
        }
    }
}

/// Copies the Markdown source of an answer.
private struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.secondary)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}
