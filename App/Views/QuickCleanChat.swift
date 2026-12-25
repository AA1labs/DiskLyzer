import SwiftUI

/// The chat column of Quick Clean. Answers are advice and nothing here removes or ticks.
struct QuickCleanChat: View {
    let model: AppModel

    var body: some View {
        @Bindable var quick = model.quick
        let subject = ChatSubject.quickClean(model)
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            ChatConversation(model: model, subject: subject, lookInside: quick.looksInside)
                .id(subject.node)
            ChatComposer(model: model, subject: subject, lookInside: $quick.looksInside)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.quickSubjectTitle).font(.headline).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text("Sends names, locations from ~, sizes and dates. "
                 + (model.quick.looksInside ? "It may also read files in this folder." : "No file contents."))
                .font(.caption).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            if model.quickRow != nil {
                Button("Ask about all suggestions") { model.askQuick(about: nil) }
                    .buttonStyle(LinkStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
