/// The blocks of a map, shared by the Sunburst and Bars views.
public struct MapLayout: Sendable {
    static let defaultMaxDepth = 12

    public let blocks: [MapBlock]

    /// `fill` is used divided by total capacity; the rest stays open.
    public init(source: some MapSource, root: UInt32, fill: Double = 1, maxDepth: Int = 12, minFraction: Double = 0.004) {
        let span = fill.isFinite ? min(max(fill, 0), 1) : 0
        guard span > 0, maxDepth >= 1, source.mapBytes(of: root) > 0 else {
            blocks = []
            return
        }
        var builder = Builder(source: source, maxDepth: maxDepth, minFraction: minFraction)
        builder.add(childrenOf: root, depth: 1, start: 0, end: span)
        blocks = builder.blocks
    }

    private struct Builder<Source: MapSource> {
        let source: Source
        let maxDepth: Int
        let minFraction: Double
        var blocks: [MapBlock] = []

        mutating func add(childrenOf parent: UInt32, depth: Int, start: Double, end: Double) {
            let children = source.mapChildren(of: parent)
            let childBytes = children.reduce(UInt64(0)) { $0 + $1.bytes }
            // Never smaller than the children, so they cannot leave the parent's span.
            let total = max(source.mapBytes(of: parent), childBytes)
            guard total > 0 else { return }
            let scale = (end - start) / Double(total)
            var cursor = start
            var placed: UInt64 = 0
            for child in children where child.bytes > 0 && Double(child.bytes) * scale >= minFraction {
                placed += child.bytes
                let next = min(start + Double(placed) * scale, end)
                blocks.append(MapBlock(node: child.id, parent: parent, depth: depth, start: cursor, end: next,
                                       kind: child.isFolder ? .folder : .file))
                if child.isFolder && depth < maxDepth {
                    add(childrenOf: child.id, depth: depth + 1, start: cursor, end: next)
                }
                cursor = next
            }
            if placed < total && end > cursor {
                blocks.append(MapBlock(node: nil, parent: parent, depth: depth, start: cursor, end: end, kind: .smaller))
            }
        }
    }
}
