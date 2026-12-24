import DiskEngine
import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

private func plain(_ text: AttributedString) -> String { String(text.characters) }

private func plain(_ blocks: [MarkdownBlock]) -> String {
    blocks.map { block in
        switch block {
        case .heading(_, let text), .paragraph(let text): plain(text)
        case .bulletItem(_, let text), .numberedItem(_, _, let text), .continuation(_, let text): plain(text)
        case .code(_, let text): text
        case .quote(let inner): plain(inner)
        case .table(let table): ([table.header] + table.rows).flatMap { $0 }.map(plain).joined(separator: " ")
        case .thematicBreak: ""
        case .row: ""
        }
    }.joined(separator: "\n")
}

private func placed(_ answer: String) -> [MarkdownBlock] { MarkdownBlock.parse(Suggestions.parse(answer)) }

private func intents(_ text: AttributedString, of word: String) -> InlinePresentationIntent {
    guard let range = text.range(of: word) else { return [] }
    return text[range].runs.first?.inlinePresentationIntent ?? []
}

@Suite struct MarkdownTests {
    @Test func headingsAndParagraphs() {
        let blocks = MarkdownBlock.parse("# One\n\n### Three\n\nSome\nwrapped text.")
        #expect(blocks == [.heading(level: 1, text: "One"), .heading(level: 3, text: "Three"),
                           .paragraph("Some wrapped text.")])
    }

    @Test func inlineStylesArePreserved() throws {
        let blocks = MarkdownBlock.parse("**bold** *italic* ~~gone~~ `code`")
        guard case .paragraph(let text) = try #require(blocks.first) else { Issue.record("not a paragraph"); return }
        #expect(intents(text, of: "bold") == .stronglyEmphasized)
        #expect(intents(text, of: "italic") == .emphasized)
        #expect(intents(text, of: "gone") == .strikethrough)
        #expect(intents(text, of: "code") == .code)
    }

    @Test func nestedLists() {
        let blocks = MarkdownBlock.parse("- one\n\n  more\n  1. sub\n  2. next\n- two\n\n3. third")
        #expect(blocks == [
            .bulletItem(depth: 0, text: "one"), .continuation(depth: 0, text: "more"),
            .numberedItem(depth: 1, ordinal: 1, text: "sub"), .numberedItem(depth: 1, ordinal: 2, text: "next"),
            .bulletItem(depth: 0, text: "two"), .numberedItem(depth: 0, ordinal: 3, text: "third")
        ])
    }

    @Test func codeQuoteAndBreak() {
        let blocks = MarkdownBlock.parse("```swift\nlet a = 1\n\nlet b = 2\n```\n\n> said\n> - item\n\n---")
        #expect(blocks == [
            .code(language: "swift", text: "let a = 1\n\nlet b = 2"),
            .quote([.paragraph("said"), .bulletItem(depth: 0, text: "item")]),
            .thematicBreak
        ])
    }

    @Test func tableWithInlineCode() throws {
        let source = "| Item | Size | What it probably is |\n|---|---|---|\n"
            + "| `Library` | 93.8 GB | App data, settings and caches |"
        let blocks = MarkdownBlock.parse(source)
        guard case .table(let table) = try #require(blocks.first) else { Issue.record("not a table"); return }
        #expect(blocks.count == 1)
        #expect(table.header.map(plain) == ["Item", "Size", "What it probably is"])
        #expect(table.rows.map { $0.map(plain) } == [["Library", "93.8 GB", "App data, settings and caches"]])
        #expect(intents(table.rows[0][0], of: "Library") == .code)
    }

    @Test func tableAlignmentAndEmptyCells() throws {
        let blocks = MarkdownBlock.parse("| a | b | c |\n|:--|:-:|--:|\n| 1 |   | 3 |")
        guard case .table(let table) = try #require(blocks.first) else { Issue.record("not a table"); return }
        #expect(table.alignments == [.left, .center, .right])
        #expect(table.rows.map { $0.map(plain) } == [["1", "", "3"]])
    }

    @Test func everyPrefixParsesAndKeepsItsWords() {
        let sample = """
        ## Overview

        Some **bold** and *italic* and ~~struck~~ text with a [linked](http://example.com) name.

        | Item | Size |
        |---|--:|
        | `Library` | 93.8 GB |

        - first
          1. nested
        - second

        > quoted

        ```swift
        print("hello")
        ```
        """
        let words = ["Overview", "bold", "italic", "struck", "linked", "name", "Item", "Size", "Library",
                     "93.8", "first", "nested", "second", "quoted", "print", "hello"]
        for length in 0...sample.count {
            let prefix = String(sample.prefix(length))
            let visible = plain(MarkdownBlock.parse(prefix))
            for word in words where prefix.contains(word) {
                #expect(visible.contains(word), "lost \(word) at \(length)")
            }
        }
    }

    @Test func linksImagesAndHTMLAreInert() {
        let blocks = MarkdownBlock.parse(
            "[go](http://a.com) ![alt](http://a.com/i.png) ![](http://a.com/j.png) <http://b.com>\n\n<div>x</div>")
        for case .paragraph(let text) in blocks {
            #expect(text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
        }
        let visible = plain(blocks)
        #expect(visible.contains("go") && visible.contains("alt") && visible.contains("<div>x</div>"))
        #expect(!visible.contains("a.com") && !visible.contains("\u{FFFC}"))
    }

    @Test func rowsSitBetweenBulletsAndNumberingCarriesOn() {
        let expected: [MarkdownBlock] = [
            .numberedItem(depth: 0, ordinal: 1, text: "one"), .row(0, depth: 0),
            .numberedItem(depth: 0, ordinal: 2, text: "two"), .row(1, depth: 0),
            .numberedItem(depth: 0, ordinal: 3, text: "three")
        ]
        #expect(placed("1. one\n[[remove: a]]\n2. two\n   [[remove: b]]\n3. three") == expected)
        #expect(placed("1. one\n\n[[remove: a]]\n\n2. two\n\n- [[remove: b]]\n\n3. three") == expected)
    }

    @Test func textAroundARowNeverBecomesCode() {
        #expect(placed("- one\n  - two\n    [[remove: a]]\n\n    more nested\n- three") == [
            .bulletItem(depth: 0, text: "one"), .bulletItem(depth: 1, text: "two"), .row(0, depth: 1),
            .continuation(depth: 1, text: "more nested"), .bulletItem(depth: 0, text: "three")
        ])
        #expect(placed("Para.\n[[remove: a]]\nAfter.") == [
            .paragraph("Para."), .row(0, depth: nil), .paragraph("After.")
        ])
    }

    @Test func rowsStayOutOfTablesAndCode() throws {
        let blocks = placed("| a |\n|---|\n| 1 |\n[[remove: a]]\n\n```\n[[remove: b]]\n```")
        guard case .table(let table) = try #require(blocks.first) else { Issue.record("not a table"); return }
        #expect(table.rows.count == 1)
        #expect(blocks.dropFirst() == [.row(0, depth: nil), .code(language: nil, text: "[[remove: b]]")])
        #expect(placed("[[remove: a]]\n| a |\n|---|\n| 1 |").count == 2)
    }

    @Test func theVerdictLineStaysHidden() {
        var turn = Turn(provider: .claude, question: "q")
        turn.answer = "Verdict: Keep\n\n# Title"
        #expect(MarkdownBlock.parse(turn.shownAnswer) == [.heading(level: 1, text: "Title")])
    }
}

private func store() -> UserDefaults {
    UserDefaults(suiteName: "disklyzer-chat-tests-\(UUID().uuidString)")!
}

@Suite @MainActor struct ChatPaneTests {
    @Test func opensAtTheDefaultWidth() {
        let pane = ChatPane(defaults: store())
        #expect(pane.isOpen && pane.width == 420)
    }

    @Test func widthIsClamped() {
        let pane = ChatPane(defaults: store())
        pane.resize(to: 100)
        #expect(pane.width == 340)
        pane.resize(to: 2000)
        #expect(pane.width == 720)
    }

    @Test func widthLeavesRoomForTheMapAndList() {
        let pane = ChatPane(defaults: store())
        pane.resize(to: 720)
        #expect(pane.width(fitting: 1240) == 1240 - 380 - 340 - 2)
        #expect(pane.width(fitting: 2000) == 720)
        #expect(pane.width(fitting: 900) == 340)
        #expect(pane.width == 720)
        #expect(ChatPane.minimumWindowWidth(chatOpen: true) == 1062)
        #expect(ChatPane.minimumWindowWidth(chatOpen: false) == 980)
    }

    @Test func visibilityAndWidthAreRemembered() {
        let defaults = store()
        let pane = ChatPane(defaults: defaults)
        pane.isOpen = false
        pane.resize(to: 500)
        let again = ChatPane(defaults: defaults)
        #expect(!again.isOpen && again.width == 500)
        defaults.set(5000, forKey: "chatWidth")
        #expect(ChatPane(defaults: defaults).width == 720)
    }

    @Test func askingAboutAnItemOpensTheChat() {
        let model = AppModel(defaults: store())
        model.chat.isOpen = false
        model.askAbout(3)
        #expect(model.chat.isOpen)
    }

    @Test func followingStopsOnScrollUpAndResumesAtTheBottom() {
        let bottom = ScrollState(offset: 600, content: 1000, container: 400)
        let grown = ScrollState(offset: 600, content: 1100, container: 400)
        let up = ScrollState(offset: 300, content: 1100, container: 400)
        #expect(ScrollState.following(true, from: bottom, to: grown))
        #expect(!ScrollState.following(true, from: grown, to: up))
        #expect(!ScrollState.following(false, from: up, to: up))
        #expect(ScrollState.following(false, from: up, to: ScrollState(offset: 700, content: 1100, container: 400)))
        let short = ScrollState(offset: 0, content: 100, container: 400)
        #expect(ScrollState.following(true, from: short, to: short))
    }
}
