import DiskEngine
import DiskInsight
import SwiftUI

/// The same layout as stacked, labelled bars with the current folder at the bottom.
struct BarsView: View {
    let model: AppModel
    private let rowHeight: CGFloat = 30

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let layout = model.map.layout
                let needed = BarsGeometry(size: proxy.size, rowHeight: rowHeight).contentHeight(for: layout)
                let size = CGSize(width: proxy.size.width, height: max(proxy.size.height, needed))
                ScrollView {
                    bars(BarsGeometry(size: size, rowHeight: rowHeight), size: size)
                }
                .defaultScrollAnchor(.bottom)
            }
            .padding(24)
            HoverCaption(model: model)
        }
    }

    private func bars(_ geometry: BarsGeometry, size: CGSize) -> some View {
        let block = model.map.layout.blocks.first { $0.id == model.hovered }
        return Canvas { context, _ in draw(context, geometry, size) }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { model.hovered = geometry.hit(point, in: model.map.layout)?.id }
            }
            .onTapGesture { point in click(geometry.hit(point, in: model.map.layout), at: point, size) }
            .onDrag { model.dragProvider(for: block?.node) } preview: {
                Text(block?.node.flatMap { model.snapshot?.info($0)?.name } ?? "")
            }
            .contextMenu {
                if let id = block?.node { NodeMenu(model: model, id: id) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Bar map. Use the list to browse.")
    }

    private func draw(_ context: GraphicsContext, _ geometry: BarsGeometry, _ size: CGSize) {
        for block in model.map.layout.blocks {
            let rect = geometry.rect(for: block).insetBy(dx: 0.5, dy: 0.5)
            guard rect.width > 0 else { continue }
            let dimmed = model.tab == .problems && model.isComplete && !model.map.flagged.contains(block.id)
            var layer = context
            layer.opacity = dimmed ? 0.16 : 1
            layer.fill(Path(rect), with: .color(Palette.color(block)))
            if block.id == model.hovered { layer.fill(Path(rect), with: .color(.white.opacity(0.28))) }
            let name = block.node.flatMap { model.snapshot?.info($0)?.name } ?? "smaller objects"
            label(name, in: rect, on: layer, color: block.kind == .folder ? .black : .white)
        }
        let root = CGRect(x: 0, y: size.height - rowHeight, width: size.width, height: rowHeight)
        context.fill(Path(root.insetBy(dx: 0.5, dy: 0.5)), with: .color(Color(white: 0.85)))
        if let info = model.map.info {
            label("\(model.title(of: info))  \(model.sizeText(info))", in: root, on: context, color: .black)
        }
    }

    private func label(_ text: String, in rect: CGRect, on context: GraphicsContext, color: Color) {
        guard rect.width > 34 else { return }
        var clipped = context
        clipped.clip(to: Path(rect.insetBy(dx: 4, dy: 0)))
        clipped.draw(Text(text).font(.system(size: 11)).foregroundStyle(color),
                     at: CGPoint(x: rect.minX + 7, y: rect.midY), anchor: .leading)
    }

    private func click(_ block: MapBlock?, at point: CGPoint, _ size: CGSize) {
        if point.y >= size.height - rowHeight { return model.goUp() }
        guard let block, let id = block.node else { return }
        if block.kind == .folder { model.enter(id) } else { model.askAbout(id) }
    }
}
