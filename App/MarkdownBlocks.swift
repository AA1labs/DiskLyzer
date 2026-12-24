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
        case .header(let level): [.heading(level: level, text: text(pieces))]
        case .blockQuote: [.quote(blocks(inner(pieces)))]
        case .unorderedList: list(inner(pieces), ordered: false, depth: 0)
        case .orderedList: list(inner(pieces), ordered: true, depth: 0)
        case .table(let columns): [.table(table(inner(pieces), columns: columns))]
        case .thematicBreak: [.thematicBreak]
        case .codeBlock(let language):
            [.code(language: language, text: String(text(pieces).characters).trimmingCharacters(in: .newlines))]
        default: paragraph(pieces)
        }
    }

    private static func paragraph(_ pieces: ArraySlice<Piece>) -> [MarkdownBlock] {
        let content = text(pieces)
        return content.characters.isEmpty ? [] : [.paragraph(content)]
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
                    let content = text(child.pieces)
                    defer { marked = true }
                    if marked { return [.continuation(depth: depth, text: content)] }
                    return ordered ? [.numberedItem(depth: depth, ordinal: ordinal, text: content)]
                        : [.bulletItem(depth: depth, text: content)]
                default: return block(child.kind, child.pieces)
                }
            }
        }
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
