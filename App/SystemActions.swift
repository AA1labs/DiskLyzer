import AppKit
import DiskEngine

/// Workspace and pasteboard actions. Paths are passed as URLs, never through a shell.
@MainActor enum SystemActions {
    static let fullDiskAccessSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    static let automationSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!

    static func openAutomationSettings() {
        NSWorkspace.shared.open(automationSettings)
    }

    /// The permission database opens only with Full Disk Access. Trying shows no prompt.
    static var hasFullDiskAccess: Bool {
        // Tests and launch-option runs do not look in the home folder.
        if LaunchOptions.isTestHost() || LaunchOptions.isAutomated() { return true }
        let database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        return (try? FileHandle(forReadingFrom: database)) != nil
    }

    static func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(fullDiskAccessSettings)
    }

    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    static func openInTerminal(_ path: String, isFolder: Bool) {
        let url = URL(fileURLWithPath: path)
        let folder = isFolder ? url : url.deletingLastPathComponent()
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            return
        }
        NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: .init()) { _, error in
            if let error { NSLog("Could not open Terminal: %@", error.localizedDescription) }
        }
    }

    /// Asks every process of these apps to quit. Never forces one.
    static func quit(_ apps: [InstalledApp]) {
        for process in NSWorkspace.shared.runningApplications {
            let one = RunningProcess(bundleIdentifier: process.bundleIdentifier, path: process.bundleURL?.path)
            if !runningApps(among: apps, running: { [one] }).isEmpty { process.terminate() }
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Scan"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
