import CoreGraphics

/// Stacked bars: the root row is at the bottom and depth grows upward.
/// To scroll a tall map, pass a size whose height is at least `contentHeight(for:)`.
public struct BarsGeometry: Sendable {
    private let size: CGSize
    private let rowHeight: CGFloat

    public init(size: CGSize, rowHeight: CGFloat = 30) {
        self.size = size
        self.rowHeight = rowHeight
    }

    public func rect(for block: MapBlock) -> CGRect {
        CGRect(x: CGFloat(block.start) * size.width,
               y: size.height - CGFloat(block.depth + 1) * rowHeight,
               width: CGFloat(block.end - block.start) * size.width,
               height: rowHeight)
    }

    public func hit(_ point: CGPoint, in layout: MapLayout) -> MapBlock? {
        layout.blocks.first { rect(for: $0).contains(point) }
    }

    /// Height of all rows, including the root row.
    public func contentHeight(for layout: MapLayout) -> CGFloat {
        CGFloat((layout.blocks.map(\.depth).max() ?? 0) + 1) * rowHeight
    }
}
