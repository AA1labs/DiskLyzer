import Foundation

/// Finds the CLIs without relying on `PATH`, which is minimal for apps opened from Finder.
struct CLILocator: Sendable {
    let home: String
    var systemFolders = ["/opt/homebrew/bin", "/usr/local/bin"]
    var path = ProcessInfo.processInfo.environment["PATH"] ?? ""

    private var searchFolders: [String] {
        ["\(home)/.local/bin", "\(home)/.claude/local"] + systemFolders
            + ["\(home)/.npm-global/bin", "\(home)/.bun/bin"]
    }

    private var pathFolders: [String] {
        // Relative entries would depend on the working folder.
        path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
    }

    func locate(_ provider: Provider) -> URL? {
        (searchFolders + pathFolders).lazy
            .map { URL(fileURLWithPath: $0).appendingPathComponent(provider.rawValue) }
            .first(where: Self.isProgram)
    }

    static func isProgram(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// The CLI's folder first, so that its own interpreter is found.
    func childPath(for executable: URL) -> String {
        let folders = [executable.deletingLastPathComponent().path] + searchFolders + pathFolders
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        return folders.filter { seen.insert($0).inserted }.joined(separator: ":")
    }

    static func childEnvironment(base: [String: String], path: String) -> [String: String] {
        var environment = base.filter { $0.key != "CLAUDECODE" && !$0.key.hasPrefix("CLAUDE_CODE_") }
        environment["PATH"] = path
        return environment
    }
}
