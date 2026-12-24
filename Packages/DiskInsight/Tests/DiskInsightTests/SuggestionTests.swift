import Foundation
import Testing
@testable import DiskInsight

private func block(_ json: String, tag: String = "disklyzer-remove") -> String { "```\(tag)\n\(json)\n```" }

private func entry(_ path: String, _ reason: String = "old cache") -> [String: String] {
    ["path": path, "reason": reason]
}

private func block(entries: [[String: String]]) throws -> String {
    block(String(decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self))
}

@Suite struct SuggestionTests {
    private let answer = "Verdict: Safe\n\nRemove the packages.\n\n```disklyzer-remove\n"
        + "[{\"path\": \"web/node_modules\", \"reason\": \"npm brings it back\"},\n {\"path\": \".\", \"reason\": \"all\"}]\n```"

    @Test func takesTheBlockOutAndReadsIt() {
        let parsed = Suggestions.parse(answer)
        #expect(parsed.visibleText == "Verdict: Safe\n\nRemove the packages.")
        #expect(parsed.items.map(\.path) == ["web/node_modules", "."])
        #expect(parsed.items.map(\.components) == [["web", "node_modules"], []])
        #expect(parsed.items.first?.reason == "npm brings it back")
    }

    @Test(arguments: ["\n", "\r\n"])
    func noPrefixEverShowsTheFenceOrTheJSON(newline: String) {
        let whole = (answer + "\nDone.").replacingOccurrences(of: "\n", with: newline)
        for length in 0...whole.unicodeScalars.count {
            let prefix = String(String.UnicodeScalarView(whole.unicodeScalars.prefix(length)))
            let visible = Suggestions.parse(prefix).visibleText
            for secret in ["`", "disklyzer", "path", "reason", "[", "{"] {
                #expect(!visible.contains(secret), "\(secret) at \(length)")
            }
        }
    }

    @Test func otherBlocksAreLeftAlone() {
        let text = "Run:\n\n```sh\nrm -r build\n```\n\n```json\n[{\"path\":\"a\",\"reason\":\"b\"}]\n```\n\n"
            + "```disklyzer-removed\n[]\n```"
        let parsed = Suggestions.parse(text)
        #expect(parsed.visibleText == text)
        #expect(parsed.items.isEmpty)
    }

    @Test func theLastBlockWins() throws {
        let text = try "a\n\(block(entries: [entry("one")]))\nb\n\(block(entries: [entry("two")]))"
        #expect(Suggestions.parse(text).items.map(\.path) == ["two"])
        #expect(Suggestions.parse(text).visibleText == "a\nb")
        #expect(Suggestions.parse(text + "\n" + block("nonsense")).items.isEmpty)
    }

    @Test(arguments: ["nonsense", "{\"path\":\"a\"}", "[{\"path\":\"a\"}]", "[1, 2]", ""])
    func malformedJSONGivesNothingAndShowsNothing(json: String) {
        let parsed = Suggestions.parse("Text\n" + block(json))
        #expect(parsed.items.isEmpty)
        #expect(parsed.visibleText == "Text")
    }

    @Test func anUnfinishedBlockGivesNothing() {
        let parsed = Suggestions.parse("Text\n```disklyzer-remove\n[{\"path\":\"a\",\"reason\":\"b\"}]")
        #expect(parsed.items.isEmpty)
        #expect(parsed.visibleText == "Text")
    }

    @Test(arguments: ["/etc", "../x", "a/../b", "a/..", "..", "a//b", "a/", "", "./a", "a/./b", "a\u{0}b",
                      "a\nb", "a\u{7F}"])
    func hostilePathsAreRejected(path: String) throws {
        let parsed = Suggestions.parse(try block(entries: [entry(path), entry("fine")]))
        #expect(parsed.items.map(\.path) == ["fine"])
    }

    @Test func duplicatesAndExtrasAreRejected() throws {
        let entries = [entry("a"), entry("a", "again")] + (1...20).map { entry("n\($0)") }
        let parsed = Suggestions.parse(try block(entries: entries))
        #expect(parsed.items.count == 12)
        #expect(parsed.items.prefix(2).map(\.path) == ["a", "n1"])
        // Two spellings of one letter are two different files.
        let spellings = Suggestions.parse(try block(entries: [entry("caf\u{E9}"), entry("cafe\u{301}")]))
        #expect(spellings.items.count == 2)
    }

    @Test func longReasonsAreCutAndControlCharactersRefused() throws {
        let parsed = Suggestions.parse(try block(entries: [
            entry("a", String(repeating: "x", count: 500)), entry("b", "one\ntwo")]))
        #expect(parsed.items.map(\.path) == ["a"])
        #expect((parsed.items.first?.reason.count ?? 0) <= 120)
    }
}
