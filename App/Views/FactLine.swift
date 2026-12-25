import SwiftUI

/// One titled fact in a row's details.
struct FactLine: View {
    let title: String
    let text: String
    /// Only for the app's own texts, never for names from the disk.
    var isMarkdown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Palette.secondary)
            (isMarkdown ? Text(.init(text)) : Text(text)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
