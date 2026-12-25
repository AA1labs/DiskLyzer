import DiskEngine
import DiskInsight
import SwiftUI

struct SunburstView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ring(SunburstGeometry(size: proxy.size))
            }
            .padding(24)
            HoverCaption(model: model)
        }
    }

    private func ring(_ geometry: SunburstGeometry) -> some View {
        let block = model.map.layout.blocks.first { $0.id == model.hovered }
        return Canvas { context, _ in draw(context, geometry) }
            .overlay { centre(geometry) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in hover(phase, geometry) }
            .onTapGesture { point in click(geometry.hit(point, in: model.map.layout)) }
            .onDrag { model.dragProvider(for: block?.node) } preview: {
                Text(block?.node.flatMap { model.snapshot?.info($0)?.name } ?? "")
            }
            .contextMenu {
                if let id = block?.node { NodeMenu(model: model, id: id) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sunburst map. Use the list to browse.")
    }

    private func draw(_ context: GraphicsContext, _ geometry: SunburstGeometry) {
        for block in model.map.layout.blocks {
            let path = Path(geometry.path(for: block))
            let dimmed = model.tab == .problems && model.isComplete && !model.map.flagged.contains(block.id)
            var layer = context
            layer.opacity = dimmed ? 0.16 : 1
            layer.fill(path, with: .color(Palette.color(block)))
            if block.id == model.hovered {
                layer.fill(path, with: .color(.white.opacity(0.28)))
            }
            context.stroke(path, with: .color(Palette.window), lineWidth: 1)
        }
    }

    private func centre(_ geometry: SunburstGeometry) -> some View {
        let parts = Format.bytes(model.map.info?.bytes ?? 0).split(separator: " ", maxSplits: 1)
        return VStack(spacing: 0) {
            Text(parts.first.map(String.init) ?? "")
                .font(.system(size: max(14, geometry.holeRadius * 0.45), weight: .light))
            Text(parts.count > 1 ? String(parts[1]) : "")
                .font(.system(size: max(10, geometry.holeRadius * 0.22), weight: .light))
                .foregroundStyle(.secondary)
            if model.isPartial(model.map.node) {
                Text("so far")
                    .font(.system(size: max(9, geometry.holeRadius * 0.14), weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: geometry.holeRadius * 1.7)
        .position(geometry.centre)
        .allowsHitTesting(false)
    }

    private func hover(_ phase: HoverPhase, _ geometry: SunburstGeometry) {
        guard case .active(let point) = phase,
              case .block(let block) = geometry.hit(point, in: model.map.layout) else {
            // Keeps the last block while a menu or drag is open.
            if case .active = phase { model.hovered = nil }
            return
        }
        model.hovered = block.id
    }

    private func click(_ hit: SunburstGeometry.Hit) {
        switch hit {
        case .centre: model.goUp()
        case .block(let block):
            guard let id = block.node else { return }
            if block.kind == .folder { model.enter(id) } else { model.askAbout(id) }
        case .none: break
        }
    }
}
