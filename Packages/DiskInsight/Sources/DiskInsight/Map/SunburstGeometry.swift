import CoreGraphics

/// Rings around a centre hole. Fractions start at 12 o'clock and run clockwise (y grows downward).
public struct SunburstGeometry: Sendable {
    public enum Hit: Equatable, Sendable { case centre, block(MapBlock), none }

    private static let holeShare: CGFloat = 0.22
    private static let thinShare: CGFloat = 0.3

    public let centre: CGPoint
    public let holeRadius: CGFloat
    private let radius: CGFloat
    private let fullRings: Int
    private let fullThickness: CGFloat

    public init(size: CGSize, fullRings: Int = 5) {
        centre = CGPoint(x: size.width / 2, y: size.height / 2)
        radius = max(0, min(size.width, size.height) / 2)
        holeRadius = radius * Self.holeShare
        self.fullRings = max(1, fullRings)
        let thinRings = max(0, MapLayout.defaultMaxDepth - self.fullRings)
        let units = CGFloat(self.fullRings) + CGFloat(thinRings) * Self.thinShare
        fullThickness = (radius - holeRadius) / units
    }

    public func radii(depth: Int) -> (inner: CGFloat, outer: CGFloat) {
        let ring = max(1, depth)
        let full = CGFloat(min(ring - 1, fullRings))
        let thin = CGFloat(max(0, ring - 1 - fullRings))
        let inner = holeRadius + fullThickness * (full + thin * Self.thinShare)
        let thickness = ring <= fullRings ? fullThickness : fullThickness * Self.thinShare
        return (min(inner, radius), min(inner + thickness, radius))
    }

    public func path(for block: MapBlock) -> CGPath {
        let (inner, outer) = radii(depth: block.depth)
        let from = angle(block.start)
        let to = angle(block.end)
        let path = CGMutablePath()
        path.addArc(center: centre, radius: outer, startAngle: from, endAngle: to, clockwise: false)
        path.addArc(center: centre, radius: inner, startAngle: to, endAngle: from, clockwise: true)
        path.closeSubpath()
        return path
    }

    public func hit(_ point: CGPoint, in layout: MapLayout) -> Hit {
        let dx = point.x - centre.x
        let dy = point.y - centre.y
        let distance = hypot(dx, dy)
        if distance < holeRadius { return .centre }
        let fraction = fraction(of: point)
        let found = layout.blocks.first { block in
            let (inner, outer) = radii(depth: block.depth)
            return distance >= inner && distance < outer && fraction >= block.start && fraction < block.end
        }
        return found.map(Hit.block) ?? .none
    }

    /// Where horizontal text of `size` sits wholly on `block`, or nil where it would stick out.
    public func labelPoint(for size: CGSize, on block: MapBlock, padding: CGFloat = 3) -> CGPoint? {
        let (inner, outer) = radii(depth: block.depth)
        let middle = angle((block.start + block.end) / 2)
        let radius = (inner + outer) / 2
        let point = CGPoint(x: centre.x + radius * cos(middle), y: centre.y + radius * sin(middle))
        let box = CGRect(origin: point, size: .zero)
            .insetBy(dx: -size.width / 2 - padding, dy: -size.height / 2 - padding)
        // The hole side is nearest at one point of the box, the rim side at one of its corners.
        let nearest = hypot(min(max(centre.x, box.minX), box.maxX) - centre.x,
                            min(max(centre.y, box.minY), box.maxY) - centre.y)
        guard nearest >= inner else { return nil }
        let span = block.end - block.start
        let fits = outline(of: box).allSatisfy { edge in
            guard hypot(edge.x - centre.x, edge.y - centre.y) <= outer else { return false }
            let past = (fraction(of: edge) - block.start + 1).truncatingRemainder(dividingBy: 1)
            return span >= 1 - 1e-9 || past <= span
        }
        return fits ? point : nil
    }

    /// Points along the edges, close enough that none can slip past a neighbour unnoticed.
    private func outline(of box: CGRect) -> [CGPoint] {
        (0...8).flatMap { step in
            let x = box.minX + box.width * CGFloat(step) / 8
            let y = box.minY + box.height * CGFloat(step) / 8
            return [CGPoint(x: x, y: box.minY), CGPoint(x: x, y: box.maxY),
                    CGPoint(x: box.minX, y: y), CGPoint(x: box.maxX, y: y)]
        }
    }

    /// Clockwise from 12 o'clock, 0..<1.
    private func fraction(of point: CGPoint) -> Double {
        let turn = Double(atan2(point.y - centre.y, point.x - centre.x)) / (2 * .pi) + 0.25
        return turn < 0 ? turn + 1 : turn
    }

    private func angle(_ fraction: Double) -> CGFloat {
        CGFloat(fraction * 2 * .pi - .pi / 2)
    }
}
