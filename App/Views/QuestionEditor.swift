import SwiftUI

/// Changes, adds, removes and reorders the quick questions.
struct QuestionEditor: View {
    private struct Line: Identifiable {
        let id = UUID()
        var text: String
    }

    let questions: QuestionList
    @State private var lines: [Line]
    @FocusState private var focused: UUID?
    @Environment(\.dismiss) private var dismiss

    init(questions: QuestionList) {
        self.questions = questions
        _lines = State(initialValue: questions.items.map { Line(text: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick questions").font(.title3.weight(.light))
            Text("One click sends the question as written. Drag to change the order.")
                .font(.callout).foregroundStyle(Palette.secondary)
            List {
                ForEach($lines) { $line in row($line) }
                    .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            HStack {
                Button("Add Question") { add() }.disabled(lines.count >= QuestionList.limit)
                Button("Restore Defaults") { lines = QuestionList.standard.map { Line(text: $0) } }
                    .buttonStyle(LinkStyle())
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    questions.save(lines.map(\.text))
                    dismiss()
                }
                .buttonStyle(.appProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520, height: 420)
        .presentationBackground(Palette.sheet)
    }

    private func row(_ line: Binding<Line>) -> some View {
        let id = line.wrappedValue.id
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(Palette.secondary).accessibilityHidden(true)
            TextField("Question", text: line.text)
                .textFieldStyle(.plain)
                .focused($focused, equals: id)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.white.opacity(focused == id ? 0.3 : 0.1)))
            Button { lines.removeAll { $0.id == id } } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondary)
                .accessibilityLabel("Remove question")
                .help("Remove question")
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityAction(named: "Move up") { move(id, by: -1) }
        .accessibilityAction(named: "Move down") { move(id, by: 1) }
    }

    private func add() {
        let line = Line(text: "")
        lines.append(line)
        focused = line.id
    }

    private func move(_ id: UUID, by step: Int) {
        guard let from = lines.firstIndex(where: { $0.id == id }), lines.indices.contains(from + step) else { return }
        lines.swapAt(from, from + step)
    }
}
