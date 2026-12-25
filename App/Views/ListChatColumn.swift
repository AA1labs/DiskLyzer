import SwiftUI

/// The chat column of a list screen. Answers are advice and nothing here removes or ticks.
struct ListChatColumn: View {
    let model: AppModel
    let title: String
    let caption: String
    let subject: ChatSubject
    /// Set while the chat is about one row.
    let askAll: (() -> Void)?
    @Binding var lookInside: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            ChatConversation(model: model, subject: subject, lookInside: lookInside)
                .id(subject.node)
            ChatComposer(model: model, subject: subject, lookInside: $lookInside)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(caption).font(.caption).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let askAll {
                Button("Ask about all of them", action: askAll).buttonStyle(LinkStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
