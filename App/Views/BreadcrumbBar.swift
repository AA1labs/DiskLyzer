import SwiftUI

/// The path as joined arrow segments. The first one leads home and the last is where you are.
struct BreadcrumbBar: View {
    struct Step: Identifiable {
        let id: Int
        let title: String
        let action: () -> Void
    }

    let steps: [Step]
    @State private var position = ScrollPosition(edge: .trailing)

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { segments }
            .defaultScrollAnchor(.leading, for: .alignment)
            .scrollPosition($position)
            // The folder you are in stays in view when the path or the window changes.
            .onScrollGeometryChange(for: [CGFloat].self) {
                [$0.contentSize.width, $0.containerSize.width]
            } action: { _, _ in
                position.scrollTo(edge: .trailing)
            }
    }

    private var segments: some View {
        HStack(spacing: ArrowSegment.gap - ArrowSegment.point) {
            ForEach(steps) { step in
                Button(step.title, action: step.action)
                    .buttonStyle(SegmentStyle(isFirst: step.id == steps.first?.id,
                                              isLast: step.id == steps.last?.id))
                    .help(step.title)
                    .accessibilityAddTraits(step.id == steps.last?.id ? .isSelected : [])
            }
        }
    }
}

/// A bar that points right unless it is the last, and is notched on the left unless it is the first.
struct ArrowSegment: Shape {
    static let point: CGFloat = 8
    static let gap: CGFloat = 2.5
    private static let radius: CGFloat = 4

    let isFirst: Bool
    let isLast: Bool

    func path(in rect: CGRect) -> Path {
        let (radius, point) = (Self.radius, Self.point)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + (isFirst ? radius : 0), y: rect.minY))
        if isLast {
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        } else {
            path.addLine(to: CGPoint(x: rect.maxX - point, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - point, y: rect.maxY))
        }
        if isFirst {
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                        tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                        tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + point, y: rect.midY))
        }
        path.closeSubpath()
        return path
    }
}

private struct SegmentStyle: ButtonStyle {
    let isFirst: Bool
    let isLast: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = ArrowSegment(isFirst: isFirst, isLast: isLast)
        configuration.label
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 220)
            .fixedSize()
            .foregroundStyle(.white)
            .padding(.leading, isFirst ? 9 : 9 + ArrowSegment.point)
            .padding(.trailing, isLast ? 9 : 5 + ArrowSegment.point)
            .frame(height: 22)
            .background(shape.fill(isFirst ? Palette.home : Palette.crumb))
            .overlay(shape.fill(.white.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.08 : 0)))
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}
