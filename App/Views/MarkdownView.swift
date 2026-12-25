import DiskInsight
import SwiftUI

/// Formatted Markdown. It is Equatable so that a finished answer is not parsed again.
struct MarkdownView: View, Equatable {
    let segments: [AnswerSegment]
    /// Rows read the model themselves, so their changes do not parse the answer again.
    let rows: RowContext

    nonisolated static func == (left: Self, right: Self) -> Bool {
        left.segments == right.segments && left.rows.turn == right.rows.turn
    }

    var body: some View {
        MarkdownBlockStack(blocks: MarkdownBlock.parse(segments), rows: rows)
            .textSelection(.enabled)
    }
}

private struct MarkdownBlockStack: View {
    let blocks: [MarkdownBlock]
    let rows: RowContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(block).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func view(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(text)
                .font(level == 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
                .padding(.top, 4)
        case .paragraph(let text): wrapped(text)
        case .bulletItem(let depth, let text): item(depth == 0 ? "•" : "◦", depth: depth, text: text)
        case .numberedItem(let depth, let ordinal, let text): item("\(ordinal).", depth: depth, text: text)
        case .continuation(let depth, let text): item("", depth: depth, text: text)
        case .code(_, let text): MarkdownCode(text: text)
        case .quote(let inner):
            MarkdownBlockStack(blocks: inner, rows: rows)
                .foregroundStyle(Palette.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 3) }
        case .table(let table): MarkdownTableView(table: table)
        case .thematicBreak: Divider()
        case .row(let index, let depth): AnswerRow(context: rows, index: index, depth: depth)
        }
    }

    private func wrapped(_ text: AttributedString) -> some View {
        Text(text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }

    private func item(_ marker: String, depth: Int, text: AttributedString) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker).monospacedDigit().foregroundStyle(Palette.secondary)
                .frame(minWidth: 14, alignment: .trailing)
            wrapped(text)
        }
        .padding(.leading, CGFloat(depth) * 20)
    }
}

private struct MarkdownCode: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .fixedSize()
                .padding(10)
        }
        .background(Palette.code, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct MarkdownTableView: View {
    private static let columnWidth: CGFloat = 90
    let table: MarkdownTable
    @State private var available: CGFloat = 0

    var body: some View {
        let needed = CGFloat(table.alignments.count) * Self.columnWidth
        Group {
            if available > 0 && needed > available {
                ScrollView(.horizontal) {
                    grid.frame(width: CGFloat(table.alignments.count) * 120).padding(.bottom, 10)
                }
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            row(table.header).fontWeight(.semibold)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, cells in
                Divider().gridCellUnsizedAxes(.horizontal)
                row(cells)
            }
        }
        .font(.callout)
    }

    private func row(_ cells: [AttributedString]) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { column, text in
                cell(text, alignment: table.alignments[column])
            }
        }
    }

    private func cell(_ text: AttributedString, alignment: MarkdownTable.Alignment) -> some View {
        // Short values such as sizes stay on one line, and the longer columns wrap.
        Text(text)
            .fixedSize(horizontal: text.characters.count <= 10, vertical: true)
            .multilineTextAlignment(alignment == .right ? .trailing : alignment == .center ? .center : .leading)
            .gridColumnAlignment(alignment == .right ? .trailing : alignment == .center ? .center : .leading)
    }
}
