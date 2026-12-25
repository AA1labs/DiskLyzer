import SwiftUI

/// The chat column of Quick Clean.
struct QuickCleanChat: View {
    let model: AppModel

    var body: some View {
        @Bindable var quick = model.quick
        ListChatColumn(
            model: model, title: model.quickSubjectTitle,
            caption: "Sends names, locations from ~, sizes and dates. "
                + (quick.looksInside ? "It may also read files in this folder." : "No file contents."),
            subject: ChatSubject.quickClean(model),
            askAll: model.quickRow == nil ? nil : { model.askQuick(about: nil) },
            lookInside: $quick.looksInside)
    }
}
