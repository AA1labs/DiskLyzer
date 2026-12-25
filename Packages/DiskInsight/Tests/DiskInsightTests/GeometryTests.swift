import CoreGraphics
import Foundation
import Testing
@testable import DiskInsight

private func point(_ geometry: SunburstGeometry, fraction: Double, radius: CGFloat) -> CGPoint {
    let angle = fraction * 2 * .pi - .pi / 2
    return CGPoint(x: geometry.centre.x + radius * cos(angle), y: geometry.centre.y + radius * sin(angle))
}

@Suite struct GeometryTests {
    let geometry = SunburstGeometry(size: CGSize(width: 800, height: 600))
    let layout = MapLayout(source: sample, root: 0, fill: 0.75)

    @Test func middleOfEveryBlockHitsIt() {
        #expect(layout.blocks.map(\.depth).max()! > 5)
        for block in layout.blocks {
            let radii = geometry.radii(depth: block.depth)
            let middle = point(geometry, fraction: (block.start + block.end) / 2, radius: (radii.inner + radii.outer) / 2)
            #expect(geometry.hit(middle, in: layout) == .block(block))
            #expect(geometry.path(for: block).contains(middle))
        }
    }

    @Test func fullCircleBlockIsHittable() {
        let full = MapLayout(source: TreeSource(rootBytes: 5, [0: [(1, 5, true)]]), root: 0)
        let radii = geometry.radii(depth: 1)
        for fraction in [0.01, 0.25, 0.5, 0.75, 0.99] {
            let p = point(geometry, fraction: fraction, radius: (radii.inner + radii.outer) / 2)
            #expect(geometry.hit(p, in: full) == .block(full.blocks[0]))
            #expect(geometry.path(for: full.blocks[0]).contains(p))
        }
    }

    @Test func centreGapAndOutside() {
        #expect(geometry.centre == CGPoint(x: 400, y: 300))
        #expect(geometry.hit(geometry.centre, in: layout) == .centre)
        let radii = geometry.radii(depth: 1)
        #expect(geometry.hit(point(geometry, fraction: 0.9, radius: radii.inner + 1), in: layout) == .none)
        #expect(geometry.hit(CGPoint(x: 0, y: 0), in: layout) == .none)
    }

    @Test func deepRingsAreThinnerAndAllFit() {
        let first = geometry.radii(depth: 1)
        let deep = geometry.radii(depth: 6)
        #expect(deep.outer - deep.inner < first.outer - first.inner)
        #expect(deep.outer > deep.inner)
        #expect(first.inner == geometry.holeRadius)
        for depth in 1...12 {
            #expect(geometry.radii(depth: depth).outer <= 300 + 1e-6)
            if depth > 1 { #expect(abs(geometry.radii(depth: depth).inner - geometry.radii(depth: depth - 1).outer) < 1e-6) }
        }
        #expect(geometry.radii(depth: 40).outer <= 300 + 1e-6)
    }

    @Test func zeroSizeDoesNotCrash() {
        let tiny = SunburstGeometry(size: .zero, fullRings: 0)
        #expect(tiny.hit(CGPoint(x: 1, y: 1), in: layout) == .none)
    }

    @Test func barsGrowUpwardAndHitTest() {
        let bars = BarsGeometry(size: CGSize(width: 1000, height: 600))
        for block in layout.blocks {
            let rect = bars.rect(for: block)
            #expect(bars.hit(CGPoint(x: rect.midX, y: rect.midY), in: layout) == block)
        }
        let one = layout.blocks.first { $0.node == 1 }!
        #expect(bars.rect(for: one) == CGRect(x: 0, y: 540, width: 450, height: 30))
        let child = layout.blocks.first { $0.node == 4 }!
        #expect(bars.rect(for: child).maxY == bars.rect(for: one).minY)
        #expect(bars.hit(CGPoint(x: 900, y: 550), in: layout) == nil)
        let deepest = layout.blocks.map(\.depth).max()!
        #expect(bars.contentHeight(for: layout) == CGFloat(deepest + 1) * 30)
        let empty = MapLayout(source: TreeSource(rootBytes: 0, [:]), root: 0)
        #expect(bars.contentHeight(for: empty) == 30)
    }
}

@Suite struct RingLabelTests {
    private let geometry = SunburstGeometry(size: CGSize(width: 600, height: 600))

    private func block(_ start: Double, _ end: Double, depth: Int = 1) -> MapBlock {
        MapBlock(node: 1, parent: 0, depth: depth, start: start, end: end, kind: .folder)
    }

    @Test func aShortNameFitsAtTheMiddleOfItsBlock() throws {
        let point = try #require(geometry.labelPoint(for: CGSize(width: 24, height: 15), on: block(0, 0.5)))
        let (inner, outer) = geometry.radii(depth: 1)
        #expect(abs(point.x - geometry.centre.x - (inner + outer) / 2) < 0.001)
        #expect(abs(point.y - geometry.centre.y) < 0.001)
    }

    @Test func aNameThatWouldOverflowIsLeftOut() {
        let name = CGSize(width: 50, height: 15)
        // At six o'clock the text runs along the ring, at three o'clock it has to cross it.
        #expect(geometry.labelPoint(for: name, on: block(0.4, 0.6)) != nil)
        #expect(geometry.labelPoint(for: name, on: block(0.15, 0.35)) == nil)
        // Longer than the chord, taller than the ring, on a thin ring.
        #expect(geometry.labelPoint(for: name, on: block(0.49, 0.51)) == nil)
        #expect(geometry.labelPoint(for: CGSize(width: 10, height: 40), on: block(0.4, 0.6)) == nil)
        #expect(geometry.labelPoint(for: CGSize(width: 400, height: 15), on: block(0, 1)) == nil)
        #expect(geometry.labelPoint(for: name, on: block(0.4, 0.6, depth: 9)) == nil)
    }
}
