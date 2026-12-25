import SwiftUI

/// The path as text. The first step leads home and the last is where you are.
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
        HStack(spacing: 2) {
            ForEach(steps) { step in
                let isLast = step.id == steps.last?.id
                if step.id != steps.first?.id {
                    Text("/").foregroundStyle(Palette.secondary).accessibilityHidden(true)
                }
                Button(step.title, action: step.action)
                    .buttonStyle(StepStyle(isLast: isLast))
                    .help(step.title)
                    .accessibilityAddTraits(isLast ? .isSelected : [])
            }
        }
    }
}

private struct StepStyle: ButtonStyle {
    let isLast: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 220)
            .fixedSize()
            .fontWeight(isLast ? .semibold : .regular)
            .foregroundStyle(isLast || isHovered ? Palette.text : Palette.secondary)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(.white.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
