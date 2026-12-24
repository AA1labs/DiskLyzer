import DiskEngine
import DiskInsight
import SwiftUI

/// The chat column: what is being asked about, the conversation, and the question field.
struct ChatSidebar: View {
    @Bindable var model: AppModel
    @State private var lookInside = false

    var body: some View {
        VStack(spacing: 0) {
            let present = model.snapshot?.info(model.target)
            if let info = present ?? model.departedTarget {
                header(info)
                Divider().overlay(Palette.separator)
                ChatConversation(model: model, turns: model.ask.turns[model.target] ?? [], isBusy: model.ask.isRunning) {
                    model.send($0, lookInside: lookInside)
                }
                .id(model.target)
                if present != nil {
                    ChatComposer(model: model, info: info, lookInside: $lookInside)
                } else {
                    Text("This item is no longer in the scan.")
                        .font(.caption).foregroundStyle(.secondary).padding(12)
                }
            } else {
                Text("Scanning...").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Looking inside is chosen again for every item.
        .onChange(of: model.target) { lookInside = false }
    }

    private func header(_ info: NodeInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ask about \(model.title(of: info))").font(.headline).lineLimit(1).truncationMode(.middle)
            Text("\(Format.bytes(info.bytes)), \(Format.count(info.fileCount, "file")), "
                 + "\(Format.count(info.folderCount, "folder")), changed \(Format.age(info.modified))")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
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
