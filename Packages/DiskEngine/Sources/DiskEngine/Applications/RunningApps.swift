import AppKit

public struct RunningProcess: Sendable {
    public let bundleIdentifier: String?
    public let path: String?
    public let executableName: String?
    public init(bundleIdentifier: String?, path: String?, executableName: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.path = path
        self.executableName = executableName
    }
    /// The name of its bundle and of its executable.
    public var names: [String] {
        let bundle = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        return [bundle, executableName].compactMap { $0 }.filter { !$0.isEmpty }
    }
}

@Sendable public func systemRunningProcesses() -> [RunningProcess] {
    NSWorkspace.shared.runningApplications.map {
        RunningProcess(bundleIdentifier: $0.bundleIdentifier, path: $0.bundleURL?.path,
                       executableName: $0.executableURL?.lastPathComponent)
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
