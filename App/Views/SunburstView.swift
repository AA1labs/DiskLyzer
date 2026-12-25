import DiskEngine
import DiskInsight
import SwiftUI

struct SunburstView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ring(SunburstGeometry(size: proxy.size), size: proxy.size)
            }
            .padding(24)
            HoverCaption(model: model)
        }
    }

    /// Only the layer on top follows the pointer, so that the map is drawn once.
    private func ring(_ geometry: SunburstGeometry, size: CGSize) -> some View {
        ZStack {
            BaseRing(data: model.map, size: size).equatable()
            RingPointer(model: model, geometry: geometry)
            centre(geometry)
        }
    }

    /// What is safe to free where there is something, and the folder's total.
    private func centre(_ geometry: SunburstGeometry) -> some View {
        let safe = model.map.freeable.safe
        let total = Format.bytes(model.map.info?.bytes ?? 0)
        let caption = max(10, geometry.holeRadius * 0.17)
        return VStack(spacing: 1) {
            Text(safe > 0 ? Format.bytes(safe) : total)
                .font(.system(size: max(14, geometry.holeRadius * 0.34), weight: .semibold))
            if safe > 0 {
                Text("safe to free").font(.system(size: caption))
                Text("of \(total)").font(.system(size: caption)).foregroundStyle(Palette.secondary)
            } else if model.isPartial(model.map.node) {
                Text("so far").font(.system(size: caption)).foregroundStyle(Palette.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: geometry.holeRadius * 1.7)
        .position(geometry.centre)
        .allowsHitTesting(false)
    }

}

/// The highlight, and everything the pointer does on the ring.
private struct RingPointer: View {
    let model: AppModel
    let geometry: SunburstGeometry

    var body: some View {
        let block = model.hovered.flatMap { model.map.blocks[$0] }
        return Canvas { context, _ in
            if let block { MapPaint.highlight(Path(geometry.path(for: block)), in: context) }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in hover(phase) }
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

    private func hover(_ phase: HoverPhase) {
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
