import DiskInsight
import SwiftUI

struct SettingsView: View {
    let ask: AskModel

    var body: some View {
        Form {
            Section("Codex") {
                LabeledContent("Permission to read files", value: ask.hasCodexConsent ? "Allowed" : "Not yet asked")
                Text(AskModel.codexWarning).font(.caption).foregroundStyle(Palette.secondary)
                Button("Ask Again Next Time") { ask.resetCodexConsent() }
                    .disabled(!ask.hasCodexConsent)
            }
            Section("Command line tools") {
                ForEach(Provider.allCases, id: \.self) { provider in
                    LabeledContent(provider.label, value: AssistantClient().locate(provider)?.path ?? "Not found")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 300)
    }
}
