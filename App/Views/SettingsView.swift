import DiskInsight
import SwiftUI

/// The Settings window with its look.
struct SettingsWindow: View {
    let model: AppModel
    var updates = Updates(driver: DormantUpdater())

    var body: some View {
        SettingsView(model: model, updates: updates).preferredColorScheme(.dark)
            .appLook()
            .scrollContentBackground(.hidden)
            .background(Palette.window)
    }
}

struct SettingsView: View {
    let model: AppModel
    let updates: Updates
    private var ask: AskModel { model.ask }

    var body: some View {
        Form {
            Section("Last scan") {
                Toggle("Remember the last scan", isOn: Binding(
                    get: { model.memory.isOn }, set: { model.setRemembering($0) }))
                Text("File and folder names and sizes are kept in a private file on this Mac. "
                     + "The file itself is never sent anywhere.")
                    .font(.caption).foregroundStyle(Palette.secondary)
                Button("Forget Last Scan") { model.forgetLastScan() }
                    .disabled(!model.canForgetScan)
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updates.checksAutomatically }, set: { updates.setChecksAutomatically($0) }))
                Toggle("Install updates automatically", isOn: Binding(
                    get: { updates.installsAutomatically }, set: { updates.setInstallsAutomatically($0) }))
                    .disabled(!updates.checksAutomatically)
                Text("Checks GitHub once a day. Nothing about you or your disk is sent.")
                    .font(.caption).foregroundStyle(Palette.secondary)
                LabeledContent("Current version", value: Bundle.main.shortVersion)
                LabeledContent("Last checked", value: updates.lastChecked.map {
                    $0.formatted(date: .abbreviated, time: .shortened)
                } ?? "Never")
                Button("Check Now") { updates.checkNow() }
                    .disabled(!updates.canCheck)
            }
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
        .frame(width: 480, height: 760)
        .onAppear { updates.refresh() }
    }
}
