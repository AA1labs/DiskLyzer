import DiskInsight
import Foundation

struct MarkdownTable: Equatable, Sendable {
    enum Alignment: Equatable, Sendable { case left, center, right }

    let alignments: [Alignment]
    let header: [AttributedString]
    let rows: [[AttributedString]]
}

/// One block of an answer. The text is not trusted, so it carries no links and no images.
enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: AttributedString)
    case paragraph(AttributedString)
    case bulletItem(depth: Int, text: AttributedString)
    case numberedItem(depth: Int, ordinal: Int, text: AttributedString)
    /// A further paragraph of the list item above it.
    case continuation(depth: Int, text: AttributedString)
    case code(language: String?, text: String)
    indirect case quote([MarkdownBlock])
    case table(MarkdownTable)
    case thematicBreak
    /// A proposed folder, by its place among the answer's proposals. `depth` is the list's, if in one.
    case row(Int, depth: Int?)

    /// Stands for a row in the Markdown, so that lists and nesting carry on around it.
    private static let mark: Character = "\u{E000}"

    /// The whole answer is read as one document, with each row where the answer put it.
    static func parse(_ segments: [AnswerSegment]) -> [MarkdownBlock] {
        var lines: [String] = []
        var rows = 0
        var followsRow = false
        for segment in segments {
            switch segment {
            case .text(let text):
                let added = text.replacingOccurrences(of: String(mark), with: "").components(separatedBy: "\n")
                // A table or a rule must not join the row's line.
                if followsRow, let first = added.first?.trimmingCharacters(in: .whitespaces),
                   ["|", "---", "==="].contains(where: first.hasPrefix) { lines.append("") }
                lines += added
                followsRow = false
            case .item:
                let previous = lines.last { !$0.allSatisfy(\.isWhitespace) } ?? ""
                if previous.trimmingCharacters(in: .whitespaces).hasPrefix("|") { lines.append("") }
                lines.append(String(repeating: " ", count: contentColumn(previous)) + "\(mark)\(rows)\(mark)")
                rows += 1
                followsRow = true
            }
        }
        return parse(lines.joined(separator: "\n"))
    }

    /// Where the text of a line starts, after any list bullet.
    private static func contentColumn(_ line: String) -> Int {
        let indent = line.prefix { $0 == " " }.count
        let rest = line.dropFirst(indent)
        let number = rest.prefix { $0.isASCII && $0.isNumber }.count
        let after = rest.dropFirst(number)
        let marks: [Character] = number == 0 ? ["-", "*", "+"] : [".", ")"]
        guard let first = after.first, marks.contains(first), after.dropFirst().first == " " else { return indent }
        return indent + number + 2
    }

    static func split(_ text: AttributedString) -> (parts: [AttributedString], rows: [Int]) {
        var parts: [AttributedString] = []
        var rows: [Int] = []
        var rest = text
        while let start = rest.characters.firstIndex(of: mark),
              let end = rest.characters[rest.characters.index(after: start)...].firstIndex(of: mark) {
            parts.append(AttributedString(rest[rest.startIndex..<start]))
            rows.append(Int(String(rest.characters[rest.characters.index(after: start)..<end])) ?? 0)
            rest = AttributedString(rest[rest.characters.index(after: end)...])
        }
        return (parts + [rest], rows)
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return [.paragraph(AttributedString(source))]
        }
        let pieces = parsed.runs.map { run in
            // Foundation lists the innermost block first.
            Piece(path: (run.presentationIntent?.components ?? []).reversed(),
                  text: AttributedString(parsed[run.range]))
        }
        let blocks = MarkdownTree.blocks(pieces[...])
        return blocks.isEmpty && !source.isEmpty ? [.paragraph(AttributedString(source))] : blocks
    }
}

/// A run of text with the blocks around it that are still to be read, outermost first.
private struct Piece {
    let path: [PresentationIntent.IntentType]
    let text: AttributedString

    var inner: Piece { Piece(path: Array(path.dropFirst()), text: text) }
}

private enum MarkdownTree {
    static func blocks(_ pieces: ArraySlice<Piece>) -> [MarkdownBlock] {
        groups(pieces).flatMap { block($0.kind, $0.pieces) }
    }

    /// Neighbouring runs that belong to the same outermost block.
    private static func groups(
        _ pieces: ArraySlice<Piece>
    ) -> [(kind: PresentationIntent.Kind?, pieces: ArraySlice<Piece>)] {
        var result: [(kind: PresentationIntent.Kind?, pieces: ArraySlice<Piece>)] = []
        var start = pieces.startIndex
        while start < pieces.endIndex {
            let first = pieces[start].path.first
            var end = start + 1
            while end < pieces.endIndex && pieces[end].path.first?.identity == first?.identity { end += 1 }
            result.append((first?.kind, pieces[start..<end]))
            start = end
        }
        return result
    }

    private static func inner(_ pieces: ArraySlice<Piece>) -> ArraySlice<Piece> { pieces.map(\.inner)[...] }

    private static func block(_ kind: PresentationIntent.Kind?, _ pieces: ArraySlice<Piece>) -> [MarkdownBlock] {
        switch kind {
        case .header(let level):
            placed(text(pieces), depth: nil) { part, _ in .heading(level: level, text: part) }
        case .blockQuote: [.quote(blocks(inner(pieces)))]
        case .unorderedList: list(inner(pieces), ordered: false, depth: 0)
        case .orderedList: list(inner(pieces), ordered: true, depth: 0)
        case .table(let columns): tableBlocks(inner(pieces), columns: columns)
        case .thematicBreak: [.thematicBreak]
        case .codeBlock(let language): code(pieces, language: language)
        default: placed(text(pieces), depth: nil) { part, _ in .paragraph(part) }
        }
    }

    /// The text cut at its rows, with empty pieces left out. `make` is told whether a piece is the first.
    private static func placed(
        _ content: AttributedString, depth: Int?, make: (AttributedString, Bool) -> MarkdownBlock
    ) -> [MarkdownBlock] {
        let (parts, rows) = MarkdownBlock.split(content)
        var result: [MarkdownBlock] = []
        var isFirst = true
        for (index, part) in parts.enumerated() {
            let trimmed = trimmed(part)
            if !trimmed.characters.isEmpty {
                result.append(make(trimmed, isFirst))
                isFirst = false
            }
            if rows.indices.contains(index) { result.append(.row(rows[index], depth: depth)) }
        }
        return result
    }

    private static func trimmed(_ text: AttributedString) -> AttributedString {
        var result = text
        while result.characters.first?.isWhitespace == true { result.characters.removeFirst() }
        while result.characters.last?.isWhitespace == true { result.characters.removeLast() }
        return result
    }

    private static func code(_ pieces: ArraySlice<Piece>, language: String?) -> [MarkdownBlock] {
        let (parts, rows) = MarkdownBlock.split(text(pieces))
        let body = parts.map { String($0.characters) }.joined().trimmingCharacters(in: .newlines)
        return [.code(language: language, text: body)] + rows.map { .row($0, depth: nil) }
    }

    private static func list(_ items: ArraySlice<Piece>, ordered: Bool, depth: Int) -> [MarkdownBlock] {
        groups(items).flatMap { item -> [MarkdownBlock] in
            guard case .listItem(let ordinal) = item.kind else { return blocks(item.pieces) }
            var marked = false
            return groups(inner(item.pieces)).flatMap { child -> [MarkdownBlock] in
                switch child.kind {
                case .unorderedList: return list(inner(child.pieces), ordered: false, depth: depth + 1)
                case .orderedList: return list(inner(child.pieces), ordered: true, depth: depth + 1)
                case .paragraph:
                    let isMarked = marked
                    let result = placed(text(child.pieces), depth: depth) { part, isFirst in
                        if isMarked || !isFirst { return .continuation(depth: depth, text: part) }
                        return ordered ? .numberedItem(depth: depth, ordinal: ordinal, text: part)
                            : .bulletItem(depth: depth, text: part)
                    }
                    marked = true
                    return result
                default: return block(child.kind, child.pieces)
                }
            }
        }
    }

    /// Rows cannot sit inside a table, so any that got there follow it.
    private static func tableBlocks(
        _ pieces: ArraySlice<Piece>, columns: [PresentationIntent.TableColumn]
    ) -> [MarkdownBlock] {
        let read = table(pieces, columns: columns)
        var rows: [Int] = []
        func clean(_ cells: [AttributedString]) -> [AttributedString] {
            cells.map { cell in
                let split = MarkdownBlock.split(cell)
                rows += split.rows
                return split.parts.reduce(AttributedString(), +)
            }
        }
        let cleaned = MarkdownTable(
            alignments: read.alignments, header: clean(read.header), rows: read.rows.map(clean))
        return [.table(cleaned)] + rows.map { .row($0, depth: nil) }
    }

    private static func table(
        _ pieces: ArraySlice<Piece>, columns: [PresentationIntent.TableColumn]
    ) -> MarkdownTable {
        var header = Array(repeating: AttributedString(), count: columns.count)
        var rows: [[AttributedString]] = []
        for row in groups(pieces) {
            var cells = Array(repeating: AttributedString(), count: columns.count)
            for cell in groups(inner(row.pieces)) {
                if case .tableCell(let column) = cell.kind, cells.indices.contains(column) {
                    cells[column] = text(cell.pieces)
                }
            }
            if case .tableHeaderRow = row.kind { header = cells } else { rows.append(cells) }
        }
        let alignments = columns.map { column -> MarkdownTable.Alignment in
            switch column.alignment {
            case .center: .center
            case .right: .right
            default: .left
            }
        }
        return MarkdownTable(alignments: alignments, header: header, rows: rows)
    }

    /// Joins the runs, keeping only the inline styles.
    private static func text(_ pieces: ArraySlice<Piece>) -> AttributedString {
        let kept: InlinePresentationIntent = [.emphasized, .stronglyEmphasized, .strikethrough, .code]
        return pieces.reduce(into: AttributedString()) { result, piece in
            let run = piece.text.runs.first
            // An image with no description leaves only a placeholder character.
            if run?.imageURL != nil && String(piece.text.characters) == "\u{FFFC}" { return }
            // Built again from the characters, so that no link, image or other attribute survives.
            var part = AttributedString(String(piece.text.characters))
            let style = run?.inlinePresentationIntent?.intersection(kept) ?? []
            if !style.isEmpty { part.inlinePresentationIntent = style }
            result += part
        }
    }
}
