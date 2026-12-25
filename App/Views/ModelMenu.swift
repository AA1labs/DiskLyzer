import DiskInsight
import SwiftUI

/// One menu for both the provider and its model.
struct ModelMenu: View {
    private static let help = "The AI that answers. Default means whatever the CLI is set to use."

    let ask: AskModel

    var body: some View {
        Menu {
            ForEach(Provider.allCases, id: \.self) { provider in
                Section(provider.label) {
                    ForEach(ask.choices(for: provider), id: \.self, content: row)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(ask.choice.shortLabel).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.app)
        .fixedSize()
        .help(Self.help)
        .accessibilityLabel("AI model")
        .accessibilityValue(ask.choice.label)
    }

    /// A toggle, which a menu draws with a check mark.
    private func row(_ choice: ModelChoice) -> some View {
        Toggle(choice.title, isOn: Binding(get: { ask.choice == choice }, set: { _ in ask.choose(choice) }))
    }
}
