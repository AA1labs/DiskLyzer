import DiskEngine
import DiskInsight
import SwiftUI

/// The ring without the pointer's highlight. It is drawn again only for a new layout or size.
struct BaseRing: View, Equatable {
    let data: MapData
    let size: CGSize

    nonisolated static func == (one: BaseRing, other: BaseRing) -> Bool {
        one.data.stamp == other.data.stamp && one.size == other.size
    }

    var body: some View {
        Canvas { context, _ in draw(context, SunburstGeometry(size: size)) }
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ geometry: SunburstGeometry) {
        PerfCount.baseDraw()
        let shapes = data.layout.blocks.map { MapShape(block: $0, path: Path(geometry.path(for: $0))) }
        MapPaint.fill(shapes, in: context, verdicts: data.verdicts)
        for shape in shapes { context.stroke(shape.path, with: .color(Palette.window), lineWidth: 1.5) }
        for shape in shapes { label(shape.block, in: context, geometry) }
    }

    /// A folder's name, where all of it fits. Stripes would make it hard to read.
    private func label(_ block: MapBlock, in context: GraphicsContext, _ geometry: SunburstGeometry) {
        let verdict = data.verdicts[block.id]
        let (inner, outer) = geometry.radii(depth: block.depth)
        // Most blocks are too small for any text, so they are not measured.
        guard block.kind == .folder, verdict != .checkFirst, outer - inner >= 18,
              (block.end - block.start) * Double(inner + outer) >= 8, let name = data.names[block.id] else { return }
        let text = context.resolve(Text(name).font(.system(size: 11))
            .foregroundStyle(verdict == nil ? Palette.text : Palette.ink))
        let size = text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
        guard let point = geometry.labelPoint(for: size, on: block) else { return }
        context.draw(text, at: point)
    }
}

/// The bars without the pointer's highlight.
struct BaseBars: View, Equatable {
    let data: MapData
    let size: CGSize
    let rowHeight: CGFloat
    /// What the bar of the folder shown says.
    let root: String

    nonisolated static func == (one: BaseBars, other: BaseBars) -> Bool {
        one.data.stamp == other.data.stamp && one.size == other.size && one.root == other.root
    }

    var body: some View {
        Canvas { context, _ in draw(context, BarsGeometry(size: size, rowHeight: rowHeight)) }
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ geometry: BarsGeometry) {
        PerfCount.baseDraw()
        let shapes = data.layout.blocks.compactMap { block -> MapShape? in
            let rect = geometry.rect(for: block).insetBy(dx: 0.5, dy: 0.5)
            return rect.width > 0 ? MapShape(block: block, path: Path(rect)) : nil
        }
        MapPaint.fill(shapes, in: context, verdicts: data.verdicts)
        for shape in shapes {
            let color = data.verdicts[shape.block.id] == nil ? Palette.text : Palette.ink
            label(data.names[shape.block.id] ?? "smaller objects", in: shape.path.boundingRect,
                  on: context, color: color)
        }
        let bar = CGRect(x: 0, y: size.height - rowHeight, width: size.width, height: rowHeight)
        context.fill(Path(bar.insetBy(dx: 0.5, dy: 0.5)), with: .color(Palette.text))
        label(root, in: bar, on: context, color: Palette.ink)
    }

    private func label(_ text: String, in rect: CGRect, on context: GraphicsContext, color: Color) {
        guard rect.width > 34 else { return }
        var clipped = context
        clipped.clip(to: Path(rect.insetBy(dx: 4, dy: 0)))
        clipped.draw(Text(text).font(.system(size: 11)).foregroundStyle(color),
                     at: CGPoint(x: rect.minX + 7, y: rect.midY), anchor: .leading)
    }
}
