import DiskEngine
import DiskInsight
import SwiftUI

struct AskPanel: View {
    @Bindable var model: AppModel
    @State private var question = ""
    @State private var lookInside = false
    @State private var preview: Draft?
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let info = model.snapshot?.info(model.target) {
                header(info)
                controls(info)
                transcript
                composer
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Looking inside is chosen again for every item.
        .onChange(of: model.target) { lookInside = false }
        .onChange(of: isTyping) { model.isTyping = isTyping }
        .onDisappear { model.isTyping = false }
        .sheet(item: $preview) { draft in
            PromptPreview(text: draft.prompt, provider: draft.provider) { model.send(draft) }
        }
    }

    private func header(_ info: NodeInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ask about \(model.title(of: info))").font(.headline).lineLimit(1).truncationMode(.middle)
            Text("\(Format.bytes(info.bytes)), \(Format.count(info.fileCount, "file")), "
                 + "\(Format.count(info.folderCount, "folder")), changed \(Format.age(info.modified))")
                .font(.caption).foregroundStyle(.secondary)
            if let assessment = info.assessment {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VerdictBadge(verdict: assessment.verdict)
                    Text([assessment.reason, assessment.remedy.map { $0 + "." }].compactMap { $0 }
                        .joined(separator: " "))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                if assessment.verdict == .safe {
                    Text("A recommendation from names and markers, not a guarantee.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func controls(_ info: NodeInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Provider", selection: $model.ask.provider) {
                    ForEach(Provider.allCases, id: \.self) { Text($0.label) }
                }
                .fixedSize()
                Spacer()
                if model.ask.provider == .claude && info.kind == .folder {
                    Toggle("Let it look inside", isOn: $lookInside)
                        .help("Claude may read and search files in this folder only, and sends what it reads.")
                }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                ForEach(QuickQuestion.allCases, id: \.self) { quick in
                    Button { ask(quick.text) } label: {
                        Text(Self.short(quick)).frame(maxWidth: .infinity)
                    }
                }
            }
            .disabled(model.ask.isRunning)
        }
    }

    private static func short(_ quick: QuickQuestion) -> String {
        switch quick {
        case .whatIsThis: "What is this?"
        case .safeToDelete: "Safe to delete?"
        case .whatUsesIt: "What uses it?"
        case .howToRestore: "How to get it back?"
        }
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(model.ask.turns[model.target] ?? []) { TurnView(turn: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
    }

    private var composer: some View {
        HStack {
            TextField("Ask a question", text: $question)
                .textFieldStyle(.plain)
                .focused($isTyping)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(isTyping ? 0.3 : 0.1)))
                .onSubmit { send() }
            Button("Show Prompt") { preview = model.draft(current, lookInside: lookInside) }
                .help("See the exact text before it is sent")
            if model.ask.isRunning {
                Button("Cancel") { model.ask.cancel() }
            } else {
                Button("Ask") { send() }.disabled(trimmed.isEmpty)
            }
        }
    }

    private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var current: String { trimmed.isEmpty ? QuickQuestion.whatIsThis.text : trimmed }

    private func send() {
        guard !model.ask.isRunning else { return }
        ask(current)
        question = ""
    }

    private func ask(_ text: String) {
        model.send(text, lookInside: lookInside)
    }
}

private struct TurnView: View {
    let turn: Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(turn.question).font(.callout.weight(.semibold))
            if let opinion = turn.opinion {
                Text("AI opinion from \(turn.provider.label): \(Self.title(opinion))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(Self.markdown(turn.shownAnswer)).textSelection(.enabled)
            if turn.isRunning { ProgressView().controlSize(.small) }
            if let error = turn.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            }
        }
    }

    private static func title(_ opinion: AIOpinion) -> String {
        switch opinion {
        case .safe: "Safe"
        case .checkFirst: "Check first"
        case .keep: "Keep"
        case .unsure: "Unsure"
        }
    }

    /// Inline styling only, with links removed because the text is not trusted.
    private static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var styled = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }
        styled.link = nil
        return styled
    }
}
