import AppKit
import DiskEngine
import DiskInsight
import SwiftUI

/// The question field with its send button and options, pinned under the conversation.
struct ChatComposer: View {
    @Bindable var model: AppModel
    let info: NodeInfo
    @Binding var lookInside: Bool
    @State private var preview: Draft?
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                field
                sendButton
            }
            options
            if !model.isComplete {
                Text(AppModel.unavailableReason).font(.caption).foregroundStyle(Palette.secondary)
            }
        }
        .padding(12)
        .onChange(of: isTyping) { model.isTyping = isTyping }
        .onDisappear { model.isTyping = false }
        .sheet(item: $preview) { draft in
            PromptPreview(text: draft.prompt, provider: draft.provider) { model.send(draft) }
        }
    }

    private var field: some View {
        @Bindable var chat = model.chat
        return TextField("Ask a question", text: $chat.draftText, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .focused($isTyping)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Palette.field, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(isTyping ? 0.3 : 0.1)))
            .onKeyPress(keys: [.return], phases: .down) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                // The field editor adds the line where the cursor is.
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                return .handled
            }
            .onSubmit { send() }
    }

    @ViewBuilder private var sendButton: some View {
        if model.ask.isRunning {
            roundButton("Stop", symbol: "stop.circle.fill") { model.ask.cancel() }
        } else {
            roundButton("Ask", symbol: "arrow.up.circle.fill") { send() }.disabled(trimmed.isEmpty)
                .availableWhenComplete(model, help: "Ask")
        }
    }

    private func roundButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 24)) }
            .buttonStyle(.plain)
            .padding(.bottom, 3)
            .accessibilityLabel(title)
            .help(title)
    }

    /// One row, or two if the text is set too large to fit the narrowest column.
    private var options: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                providerOptions
                Spacer(minLength: 0)
                actions
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { providerOptions }
                HStack(spacing: 6) { actions }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
    }

    @ViewBuilder private var providerOptions: some View {
        Picker("Provider", selection: $model.ask.provider) {
            ForEach(Provider.allCases, id: \.self) { Text($0.label) }
        }
        .labelsHidden()
        .fixedSize()
        if model.ask.provider == .claude && info.kind == .folder {
            Toggle("Let it look inside", isOn: $lookInside)
                .fixedSize()
                .availableWhenComplete(
                    model, help: "Claude may read and search files in this folder only, and sends what it reads.")
        }
    }

    @ViewBuilder private var actions: some View {
        if !(model.ask.turns[model.target] ?? []).isEmpty { quickMenu }
        Button("Show Prompt") { preview = model.draft(current, lookInside: lookInside) }
            .buttonStyle(LinkStyle())
            .fixedSize()
            .availableWhenComplete(model, help: "See the exact text before it is sent")
    }

    private var quickMenu: some View {
        Menu {
            ForEach(QuickQuestion.allCases, id: \.self) { quick in
                Button(quick.shortText) { model.send(quick.text, lookInside: lookInside) }
            }
        } label: {
            Image(systemName: "text.bubble")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.ask.isRunning)
        .accessibilityLabel("Quick questions")
        .availableWhenComplete(model, help: "Quick questions")
    }

    private var trimmed: String { model.chat.draftText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var current: String { trimmed.isEmpty ? QuickQuestion.whatIsThis.text : trimmed }

    private func send() {
        // Return in an empty field must not send anything.
        guard !model.ask.isRunning, !trimmed.isEmpty else { return }
        model.send(trimmed, lookInside: lookInside)
        model.chat.draftText = ""
    }
}
