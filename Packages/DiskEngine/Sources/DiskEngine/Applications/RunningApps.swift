import AppKit

public struct RunningProcess: Sendable {
    public let bundleIdentifier: String?
    public let path: String?
    public init(bundleIdentifier: String?, path: String?) {
        self.bundleIdentifier = bundleIdentifier
        self.path = path
    }
}

@Sendable public func systemRunningProcesses() -> [RunningProcess] {
    NSWorkspace.shared.runningApplications.map {
        RunningProcess(bundleIdentifier: $0.bundleIdentifier, path: $0.bundleURL?.path)
    }
}

/// The selected apps that are running, or have a helper running. Nothing is terminated.
public func runningApps(among selected: [InstalledApp],
                        running: () -> [RunningProcess] = systemRunningProcesses) -> [InstalledApp] {
    let processes = running()
    return selected.filter { app in
        processes.contains { process in
            if let id = app.bundleIdentifier, process.bundleIdentifier == id { return true }
            return process.path.map { isPath($0, within: app.path) } ?? false
        }
    }
}
