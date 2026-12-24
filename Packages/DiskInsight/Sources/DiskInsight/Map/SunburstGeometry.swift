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
        var fraction = Double(atan2(dy, dx)) / (2 * .pi) + 0.25
        if fraction < 0 { fraction += 1 }
        let found = layout.blocks.first { block in
            let (inner, outer) = radii(depth: block.depth)
            return distance >= inner && distance < outer && fraction >= block.start && fraction < block.end
        }
        return found.map(Hit.block) ?? .none
    }

    private func angle(_ fraction: Double) -> CGFloat {
        CGFloat(fraction * 2 * .pi - .pi / 2)
    }
}
