import SwiftUI

/// The tools as large tiles, in as many columns as fit.
struct ToolGrid: View {
    let model: AppModel
    let width: CGFloat

    static let inset: CGFloat = 16

    private var columns: [GridItem] {
        let count = width >= 880 ? 4 : width >= 620 ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: count)
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Tool.allCases, id: \.self) { ToolTile(model: model, tool: $0) }
        }
        // The hover reaches past the icons, which line up with the disk block.
        .padding(.horizontal, -Self.inset)
    }
}

private struct ToolTile: View {
    let model: AppModel
    let tool: Tool

    var body: some View {
        let status = model.status(of: tool)
        let warning = tool == .quickClean && model.isLowOnSpace ? "This disk is almost full" : nil
        Button { model.open(tool) } label: { label(line: tool.line(for: status), warning: warning) }
            .buttonStyle(RowButtonStyle(
                insets: EdgeInsets(top: 14, leading: Self.inset, bottom: 14, trailing: Self.inset), radius: 12))
            .disabled(model.scanning != nil || (tool == .trash && model.isRemoving))
            // The keyboard can still rest on a tile that a scan has just switched off.
            .focusEffectDisabled(model.scanning != nil)
            .help(tool.spoken(for: status, warning: warning))
            .accessibilityLabel(tool.spoken(for: status, warning: warning))
    }

    private static var inset: CGFloat { ToolGrid.inset }

    private func label(line: String, warning: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: tool.symbol).resizable().scaledToFit().fontWeight(.light)
                .symbolRenderingMode(.monochrome)
                .frame(width: 34, height: 34, alignment: .leading)
                .padding(.bottom, 8)
            Text(tool.title).font(.system(size: 19))
            Group {
                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.checkFirst)
                } else {
                    Text(line).foregroundStyle(Palette.secondary).monospacedDigit()
                }
            }
            .font(.callout).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
