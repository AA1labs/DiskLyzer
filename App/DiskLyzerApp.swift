import SwiftUI

@main
struct DiskLyzerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var updates: Updates
    @Environment(\.openWindow) private var openWindow

    init() {
        let model = AppModel(store: LaunchOptions.store())
        _model = State(initialValue: model)
        _updates = State(initialValue: Updates(driver: Updates.makeDriver(isBusy: { [weak model] in
            model?.isBusyForUpdate ?? false
        })))
    }

    var body: some Scene {
        Window("DiskLyzer", id: "main") {
            if LaunchOptions.isTestHost() {
                // Nothing to click and no launch work, so that a test run reads no real folder.
                Color.clear.onAppear { NSApp.windows.forEach { $0.alphaValue = 0 } }
            } else {
                RootView(model: model)
                    .frame(minWidth: ChatPane.minimumWindowWidth(
                        chatOpen: model.chat.isOpen && model.screen == .browser), minHeight: 640)
                    .preferredColorScheme(.dark)
                    .onAppear {
                        delegate.model = model
                        LaunchOptions.apply(to: model)
                    }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About DiskLyzer") { openWindow(id: "about") }
                Button("Check for Updates...") { updates.checkNow() }
                    .disabled(!updates.canCheck)
            }
            CommandGroup(after: .toolbar) {
                Button(model.chat.isOpen ? "Hide Chat" : "Show Chat") { model.chat.isOpen.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(model.screen != .browser)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { undo() }.keyboardShortcut("z")
                Button("Redo") { NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Button("Add to Review List") { model.collectSelected() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!model.canCollectSelected)
            }
            CommandMenu("Go") {
                Button("Back") { model.goBack() }.keyboardShortcut("[")
                Button("Forward") { model.goForward() }.keyboardShortcut("]")
                Button("Enclosing Folder") { model.goUp() }.keyboardShortcut(.upArrow)
                Divider()
                Button(AppModel.homeTitle) { model.showStart() }.keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Rescan") { model.rescan() }.keyboardShortcut("r")
                    .disabled(model.scanning != nil)
                Button("Full Rescan") { model.fullRescan() }.keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(model.scanning != nil || model.screen != .browser)
            }
        }
        Window("About DiskLyzer", id: "about") {
            AboutView().preferredColorScheme(.dark)
                .appLook()
                .background(Palette.window)
        }
        .windowResizability(.contentSize)
        Settings { SettingsWindow(model: model, updates: updates) }
    }

    /// A text field keeps its own undo. Otherwise it brings back what was last moved to the Trash.
    private func undo() {
        if NSApp.keyWindow?.firstResponder is NSText {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
        } else {
            Task { await model.undoLast() }
        }
    }
}

/// Holds back quitting until it is safe.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnfinishedWork else { return .terminateNow }
        Task {
            await model.finishBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        Group {
            switch model.screen {
            case .start: StartView(model: model)
            case .browser: BrowserView(model: model)
            case .applications: ApplicationsView(model: model)
            case .quickClean: QuickCleanView(model: model)
            case .leftovers: SweepView(model: model, list: model.leftovers)
            case .installers: SweepView(model: model, list: model.installers)
            }
        }
        .background(Palette.window)
        .appLook()
        .sheet(isPresented: $model.collector.isReviewing) { ReviewSheet(model: model) }
        .sheet(isPresented: Binding(get: { model.trash.stage != .idle }, set: { if !$0 { model.trash.cancel() } })) {
            EmptyTrashSheet(trash: model.trash)
        }
        .alert("Let Codex read your files?", isPresented: $model.ask.needsCodexConsent) {
            Button("Allow Codex") { model.ask.giveCodexConsent() }
            Button("Cancel", role: .cancel) { model.ask.declineCodexConsent() }
        } message: {
            Text(AskModel.codexWarning)
        }
    }
}

extension View {
    /// The colours and buttons of every window. A third, faint level keeps system fills faint.
    func appLook() -> some View {
        foregroundStyle(Palette.text, Palette.secondary, Color.white.opacity(0.25))
            .tint(Palette.accent)
            .buttonStyle(.app)
    }
}
