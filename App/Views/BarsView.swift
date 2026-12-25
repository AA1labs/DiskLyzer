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

    /// Only the layer on top follows the pointer, so that the map is drawn once.
    private func bars(_ geometry: BarsGeometry, size: CGSize) -> some View {
        let root = model.map.info.map { "\(model.title(of: $0))  \(model.sizeText($0))" } ?? ""
        return ZStack {
            BaseBars(data: model.map, size: size, rowHeight: rowHeight, root: root).equatable()
            BarsPointer(model: model, geometry: geometry, size: size, rowHeight: rowHeight)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// The highlight, and everything the pointer does on the bars.
private struct BarsPointer: View {
    let model: AppModel
    let geometry: BarsGeometry
    let size: CGSize
    let rowHeight: CGFloat

    var body: some View {
        let block = model.hovered.flatMap { model.map.blocks[$0] }
        return Canvas { context, _ in
            if let block {
                MapPaint.highlight(Path(geometry.rect(for: block).insetBy(dx: 0.5, dy: 0.5)), in: context)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase { model.hovered = geometry.hit(point, in: model.map.layout)?.id }
        }
        .onTapGesture { point in click(geometry.hit(point, in: model.map.layout), at: point) }
        .onDrag { model.dragProvider(for: block?.node) } preview: {
            Text(block?.node.flatMap { model.snapshot?.info($0)?.name } ?? "")
        }
        .contextMenu {
            if let id = block?.node { NodeMenu(model: model, id: id) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bar map. Use the list to browse.")
    }

    private func click(_ block: MapBlock?, at point: CGPoint) {
        if point.y >= size.height - rowHeight { return model.goUp() }
        guard let block, let id = block.node else { return }
        if block.kind == .folder { model.enter(id) } else { model.askAbout(id) }
    }
}
