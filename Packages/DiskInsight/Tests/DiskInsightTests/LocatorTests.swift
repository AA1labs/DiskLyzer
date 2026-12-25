import Foundation
import Testing
@testable import DiskInsight

private func makeExecutable(_ url: URL, _ text: String = "#!/bin/sh\n") throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@Suite struct LocatorTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")

    @Test func searchesHomeFoldersBeforePath() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let onPath = home.appendingPathComponent("elsewhere/claude")
        try makeExecutable(onPath)
        var locator = CLILocator(home: home.path, systemFolders: [], path: onPath.deletingLastPathComponent().path)
        #expect(locator.locate(.claude)?.path == onPath.path)
        let local = home.appendingPathComponent(".local/bin/claude")
        try makeExecutable(local)
        locator = CLILocator(home: home.path, systemFolders: [], path: onPath.deletingLastPathComponent().path)
        #expect(locator.locate(.claude)?.path == local.path)
        #expect(locator.locate(.codex) == nil)
    }

    @Test(arguments: [".npm-global/bin", ".bun/bin", ".volta/bin", ".asdf/shims", ".local/share/mise/shims",
                      ".nvm/versions/node/v20.1.0/bin"])
    func findsCLIsWhereOtherInstallersPutThem(_ folder: String) throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let program = home.appendingPathComponent("\(folder)/codex")
        try makeExecutable(program)
        let locator = CLILocator(home: home.path, systemFolders: [], path: "")
        #expect(locator.locate(.codex)?.path == program.path)
        #expect(locator.childPath(for: URL(fileURLWithPath: "/somewhere/bin/codex")).split(separator: ":")
            .contains(Substring(program.deletingLastPathComponent().path)))
    }

    @Test func newestNodeVersionWinsAndExistingPlacesComeFirst() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        func nvm(_ version: String) -> URL { home.appendingPathComponent(".nvm/versions/node/\(version)/bin/claude") }
        for version in ["v9.11.2", "v22.3.0", "v18.20.1"] { try makeExecutable(nvm(version)) }
        var locator = CLILocator(home: home.path, systemFolders: [], path: "")
        #expect(locator.locate(.claude)?.path == nvm("v22.3.0").path)

        let onPath = home.appendingPathComponent("elsewhere/claude")
        try makeExecutable(onPath)
        locator = CLILocator(home: home.path, systemFolders: [], path: onPath.deletingLastPathComponent().path)
        #expect(locator.locate(.claude)?.path == onPath.path)
    }

    @Test func onlyExecutableRegularFilesCountFollowingLinks() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let files = FileManager.default
        let real = home.appendingPathComponent("lib/cli.js")
        try makeExecutable(real)
        let link = home.appendingPathComponent("link")
        try files.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(CLILocator.isProgram(link))

        let dangling = home.appendingPathComponent("dangling")
        try files.createSymbolicLink(atPath: dangling.path, withDestinationPath: home.path + "/nothing")
        let folderLink = home.appendingPathComponent("folder-link")
        try files.createSymbolicLink(at: folderLink, withDestinationURL: home)
        let pipe = home.appendingPathComponent("pipe")
        #expect(mkfifo(pipe.path, 0o755) == 0)
        let plain = home.appendingPathComponent("plain")
        try "x".write(to: plain, atomically: true, encoding: .utf8)
        for url in [dangling, folderLink, pipe, plain, home] { #expect(!CLILocator.isProgram(url)) }
    }

    @Test func aNodeScriptInstalledByNpmFindsTheNodeBesideIt() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent(".nvm/versions/node/v22.3.0/bin")
        let node = bin.appendingPathComponent("node")
        try makeExecutable(node, "#!/bin/sh\necho fake-node\n")
        let script = home.appendingPathComponent(".nvm/versions/node/v22.3.0/lib/cli.js")
        try makeExecutable(script, "#!/usr/bin/env node\n")
        try FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("claude"),
                                                   withDestinationURL: script)
        let locator = CLILocator(home: home.path, systemFolders: [], path: "/usr/bin:/bin")
        let found = try #require(locator.locate(.claude))

        let process = Process()
        let output = Pipe()
        process.executableURL = found
        process.environment = CLILocator.childEnvironment(base: [:], path: locator.childPath(for: found))
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        #expect(String(decoding: data, as: UTF8.self) == "fake-node\n")
    }

    @Test func overrideWinsAndMustBeExecutable() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let custom = home.appendingPathComponent("custom")
        try makeExecutable(custom)
        #expect(AssistantClient(overrides: [.claude: custom.path]).locate(.claude)?.path == custom.path)
        #expect(AssistantClient(overrides: [.claude: home.path]).locate(.claude) == nil)
        #expect(AssistantClient(overrides: [.claude: "/nonexistent/claude"]).locate(.claude) == nil)
    }

    @Test func childPathHasOwnFolderAndKnownFoldersOnceEvenWithMinimalPath() {
        let locator = CLILocator(home: "/Users/example", path: "/usr/bin:/bin:relative:/opt/homebrew/bin")
        let entries = locator.childPath(for: URL(fileURLWithPath: "/somewhere/bin/codex")).split(separator: ":").map(String.init)
        #expect(entries.first == "/somewhere/bin")
        for expected in ["/Users/example/.local/bin", "/Users/example/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                         "/Users/example/.npm-global/bin", "/Users/example/.bun/bin", "/usr/bin", "/bin"] {
            #expect(entries.contains(expected))
        }
        #expect(!entries.contains("relative"))
        #expect(Set(entries).count == entries.count)
    }

    @Test func environmentDropsClaudeCodeVariables() {
        let base = ["CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "HOME": "/Users/example", "PATH": "/bin"]
        let result = CLILocator.childEnvironment(base: base, path: "/a:/b")
        #expect(result == ["HOME": "/Users/example", "PATH": "/a:/b"])
    }
}
