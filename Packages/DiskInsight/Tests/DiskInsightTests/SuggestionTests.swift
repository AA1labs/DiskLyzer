import Foundation
import Testing
@testable import DiskInsight

private func paths(_ answer: String) -> [String] { Suggestions.items(Suggestions.parse(answer)).map(\.path) }
private func visible(_ answer: String) -> String { Suggestions.visibleText(Suggestions.parse(answer)) }

@Suite struct SuggestionTests {
    private let answer = """
    Verdict: Safe

    1. The packages come back with npm.
    [[remove: web/node_modules]]
    2. All of it is old.
       - and the folder
         [[remove: .]]

    Done.
    """

    @Test func splitsTheAnswerAroundTheMarkers() {
        let segments = Suggestions.parse(answer)
        #expect(segments == [
            .text("Verdict: Safe\n\n1. The packages come back with npm."),
            .item(Suggestion(path: "web/node_modules", components: ["web", "node_modules"])),
            .text("2. All of it is old.\n   - and the folder"),
            .item(Suggestion(path: ".", components: [])),
            .text("\nDone.")
        ])
        #expect(!visible(answer).contains("remove:"))
    }

    @Test(arguments: ["[[remove: a]]", "   [[remove: a]]  ", "- [[remove: a]]", "* [[remove: a]]",
                      "+ [[remove: a]]", "12. [[remove: a]]", "[[remove:a]]"])
    func acceptsSpacesAndABulletBeforeTheMarker(line: String) {
        #expect(paths("Text\n\(line)\nmore") == ["a"])
        #expect(visible("Text\n\(line)\nmore") == "Text\nmore")
    }

    @Test(arguments: ["\n", "\r\n"])
    func noPrefixEverShowsAPartOfAMarker(newline: String) {
        let whole = "Keep this.\n- old caches\n  [[remove: a/b c]]\n[[remove: d]]\n- [[remove: e]]\nEnd."
            .replacingOccurrences(of: "\n", with: newline)
        for length in 0...whole.unicodeScalars.count {
            let prefix = String(String.UnicodeScalarView(whole.unicodeScalars.prefix(length)))
            let shown = visible(prefix)
            for secret in ["[", "]", "remove", "a/b"] {
                #expect(!shown.contains(secret), "\(secret) at \(length)")
            }
        }
    }

    @Test(arguments: ["```\n[[remove: a]]\n```", "~~~text\n[[remove: a]]\n~~~", "````\n```\n[[remove: a]]\n````",
                      "- item\n\n  ```\n  [[remove: a]]\n  ```", "```\n[[remove: a]]", "```\n[[rem"])
    func markersInCodeArePlainText(text: String) {
        #expect(paths(text).isEmpty)
        #expect(visible(text) == text)
    }

    @Test(arguments: ["Use [[remove: a]] here.", "[[remove: a]] because it is old", "`[[remove: a]]`",
                      "[link](x)\n[1]"])
    func markersInsideProseStayText(text: String) {
        #expect(paths(text).isEmpty)
        #expect(visible(text) == text)
    }

    @Test(arguments: ["/etc", "../x", "a/../b", "a/..", "..", "a//b", "a/", "", "./a", "a/./b", "a\u{0}b",
                      "a\u{7F}", "a\tb", "a]] [[remove: b"])
    func hostilePathsVanishWithoutARow(path: String) {
        let text = "Text\n[[remove: \(path)]]\n[[remove: fine]]\nEnd"
        #expect(paths(text) == ["fine"])
        #expect(visible(text) == "Text\nEnd")
    }

    @Test func unfinishedMarkersVanish() {
        #expect(visible("Text\n[[remove: a\nmore") == "Text\nmore")
        #expect(paths("Text\n[[remove: a\nmore").isEmpty)
        #expect(visible("Text\n[[remove: a]") == "Text")
    }

    @Test func atMostTwelveFoldersAndRepeatsAreKept() {
        let lines = (["a", "a"] + (1...20).map { "n\($0)" } + ["a"]).map { "[[remove: \($0)]]" }
        let found = paths(lines.joined(separator: "\n"))
        #expect(Set(found).count == 12)
        #expect(found.filter { $0 == "a" }.count == 3)
        // Two spellings of one letter are two different files.
        let spellings = paths("[[remove: caf\u{E9}]]\n[[remove: cafe\u{301}]]")
        #expect(spellings.map { Array($0.utf8) }.count == 2 && spellings.count == 2)
    }

    @Test func anAnswerWithoutMarkersIsUntouched() {
        let text = "Run:\n\n```sh\nrm -r build\n```\n"
        #expect(Suggestions.parse(text) == [.text(text)])
    }
}
