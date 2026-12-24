import Foundation
import Testing
@testable import DiskInsight

private func makeExecutable(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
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
