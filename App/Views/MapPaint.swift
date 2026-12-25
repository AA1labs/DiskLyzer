import DiskEngine
import DiskInsight
import SwiftUI

/// A block of the map with the outline it is drawn as.
struct MapShape {
    let block: MapBlock
    let path: Path
}

/// Colour means safety, and both maps fill their blocks here.
enum MapPaint {
    static func fill(_ shapes: [MapShape], in context: GraphicsContext, verdicts: [String: Verdict]) {
        var striped = Path()
        for shape in shapes {
            switch verdicts[shape.block.id] {
            case .safe: context.fill(shape.path, with: .color(Palette.safe))
            case .checkFirst: striped.addPath(shape.path)
            default: context.fill(shape.path, with: .color(Palette.plain(depth: shape.block.depth)))
            }
        }
        // All at once, so that many blocks cost no more than one.
        stripes(striped, in: context)
    }

    static func highlight(_ path: Path, in context: GraphicsContext) {
        context.fill(path, with: .color(.white.opacity(0.28)))
    }

    static func stripes(_ area: Path, in context: GraphicsContext) {
        guard !area.isEmpty else { return }
        context.fill(area, with: .color(Palette.checkFirst))
        let bounds = area.boundingRect
        var lines = Path()
        for x in stride(from: bounds.minX - bounds.height, to: bounds.maxX, by: 11) {
            lines.move(to: CGPoint(x: x, y: bounds.maxY))
            lines.addLine(to: CGPoint(x: x + bounds.height, y: bounds.minY))
        }
        var clipped = context
        clipped.clip(to: area)
        clipped.stroke(lines, with: .color(Palette.stripe), lineWidth: 3)
    }
}

/// The mark of a verdict, striped for Check first as on the map.
struct VerdictSwatch: View {
    let verdict: Verdict?
    var size = CGSize(width: 10, height: 22)

    var body: some View {
        Canvas { context, area in
            let shape = Path(roundedRect: CGRect(origin: .zero, size: area), cornerRadius: 3)
            switch verdict {
            case .safe: context.fill(shape, with: .color(Palette.safe))
            case .checkFirst: MapPaint.stripes(shape, in: context)
            default: context.fill(shape, with: .color(Palette.plain))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// What the colours of the map mean.
struct MapLegend: View {
    var body: some View {
        HStack(spacing: 18) {
            entry("Safe", .safe)
            entry("Check first", .checkFirst)
            entry("Not flagged", nil)
        }
        .font(.callout)
        .foregroundStyle(Palette.secondary)
        .padding(.bottom, 10)
    }

    private func entry(_ title: String, _ verdict: Verdict?) -> some View {
        HStack(spacing: 6) {
            VerdictSwatch(verdict: verdict, size: CGSize(width: 13, height: 13)).accessibilityHidden(true)
            Text(title)
        }
    }
}
