/// One child of a folder, as the map needs it.
public struct MapItem: Sendable {
    public let id: UInt32
    public let bytes: UInt64
    public let isFolder: Bool

    public init(id: UInt32, bytes: UInt64, isFolder: Bool) {
        self.id = id
        self.bytes = bytes
        self.isFolder = isFolder
    }
}

public protocol MapSource: Sendable {
    func mapBytes(of id: UInt32) -> UInt64
    /// Largest first.
    func mapChildren(of id: UInt32) -> [MapItem]
}

public struct MapBlock: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case folder, file, smaller }

    public let id: String
    /// Nil for `.smaller`.
    public let node: UInt32?
    public let parent: UInt32
    /// 1 is the first ring.
    public let depth: Int
    /// Fractions of the whole, 0...1.
    public let start: Double
    public let end: Double
    public let kind: Kind
    /// 0..<1, from the middle of the span.
    public let hue: Double

    init(node: UInt32?, parent: UInt32, depth: Int, start: Double, end: Double, kind: Kind) {
        self.id = node.map { "\($0)" } ?? "smaller-\(parent)"
        self.node = node
        self.parent = parent
        self.depth = depth
        self.start = start
        self.end = end
        self.kind = kind
        self.hue = ((start + end) / 2).truncatingRemainder(dividingBy: 1)
    }
}
