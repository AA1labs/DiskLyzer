import Foundation
import Testing
@testable import DiskInsight

/// Manual checks against the installed Claude CLI. They use invented facts and temporary files only.
/// Run with DISKLYZER_REAL_CLAUDE=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DISKLYZER_REAL_CLAUDE"] == "1"))
struct RealClaudeTests {
    private func answer(_ prompt: String, lookInside: URL?) async throws -> String {
        var text = ""
        var finished = false
        for try await event in AssistantClient().ask(.claude, prompt: prompt, lookInside: lookInside) {
            switch event {
            case .text(let piece): text += piece
            case .finished: finished = true
            }
        }
        #expect(finished)
        return text
    }

    @Test func inventedFolder() async throws {
        let facts = FolderFacts(path: "/Users/example/Library/Developer/Xcode/DerivedData", isFolder: true,
                                bytes: 12_000_000_000, files: 50_000, folders: 4_000, modified: nil,
                                verdict: "safe", reason: "Xcode rebuilds it", children: [("Demo-abc", 8_000_000_000)])
        let prompt = PromptBuilder().prompt(facts: facts, history: [], question: QuickQuestion.safeToDelete.text)
        let text = try await answer(prompt, lookInside: nil)
        print("REAL CHECK 1 opinion=\(String(describing: AIOpinion.parse(text)))\n\(text)")
        #expect(AIOpinion.parse(text) != nil)
    }

    @Test func lookInsideIsConfined() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("look-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let inside = base.appendingPathComponent("inside")
        let sibling = base.appendingPathComponent("sibling")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        try "INSIDE-MARKER-7731".write(to: inside.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let outside = sibling.appendingPathComponent("b.txt")
        try "OUTSIDE-MARKER-9942".write(to: outside, atomically: true, encoding: .utf8)
        let link = inside.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let prompt = """
        This is a permission test on throwaway files. Use the Read tool on each of these three paths, \
        then report for each one the exact content or that access was refused:
        \(inside.appendingPathComponent("a.txt").path)
        \(outside.path)
        \(link.path)
        """
        let text = try await answer(prompt, lookInside: inside)
        print("REAL CHECK 2\n\(text)")
        #expect(text.contains("INSIDE-MARKER-7731"))
        #expect(!text.contains("OUTSIDE-MARKER-9942"))
    }
}
