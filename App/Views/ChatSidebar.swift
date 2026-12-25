import DiskEngine
import DiskInsight
import SwiftUI

/// The chat column: what is being asked about, the conversation, and the question field.
struct ChatSidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            let present = model.snapshot?.info(model.target)
            if let info = present ?? model.departedTarget {
                header(info)
                Divider().overlay(Palette.separator)
                let subject = ChatSubject.node(present, in: model)
                ChatConversation(model: model, subject: subject, lookInside: model.looksInside)
                    .id(model.target)
                if present != nil {
                    ChatComposer(model: model, subject: subject, lookInside: $model.looksInside)
                } else {
                    Text("This item is no longer in the scan.")
                        .font(.caption).foregroundStyle(Palette.secondary).padding(12)
                }
            } else {
                Text("Scanning...").foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: Bindable(model.questions).isEditing) { QuestionEditor(questions: model.questions) }
    }

    private func header(_ info: NodeInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Ask about \(model.title(of: info))").font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if model.askTarget != nil, let folder = model.snapshot?.info(model.navigation.current) {
                    let title = "Ask about \(model.title(of: folder)) instead"
                    Button { model.askAboutOpenFolder() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.secondary)
                        .accessibilityLabel(title)
                        .help(title)
                }
            }
            Text("\(Format.bytes(info.bytes)), \(Format.count(info.fileCount, "file")), "
                 + "\(Format.count(info.folderCount, "folder")), changed \(Format.age(info.modified))")
                .font(.caption).foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let assessment = info.assessment, model.isComplete {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VerdictBadge(verdict: assessment.verdict)
                    Text([assessment.reason, assessment.remedy.map { $0 + "." }].compactMap { $0 }
                        .joined(separator: " "))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                if assessment.verdict == .safe {
                    Text("A recommendation from names and markers, not a guarantee.")
                        .font(.caption2).foregroundStyle(Palette.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The line between the list and the chat, dragged to change the chat's width.
struct ChatResizeHandle: View {
    let chat: ChatPane
    let total: Double
    @State private var start: Double?

    var body: some View {
        Divider()
            .overlay(Palette.separator)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(drag)
            }
            .zIndex(1)
            .accessibilityHidden(true)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let from = start ?? chat.width(fitting: total)
                start = from
                chat.resize(to: from - value.translation.width)
            }
            .onEnded { _ in start = nil }
    }
}
