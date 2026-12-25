import SwiftUI

/// A whole row or tile that can be clicked: lit under the pointer or keyboard, darker while pressed.
struct RowButtonStyle: ButtonStyle {
    /// Nil to fit the content.
    var height: CGFloat?
    var insets = EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
    var radius: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, style: self)
    }

    private struct Row: View {
        let configuration: Configuration
        let style: RowButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @State private var isPointerOver = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.radius)
            configuration.label
                .frame(height: style.height)
                .padding(style.insets)
                .background(background, in: shape)
                .contentShape(Rectangle())
                .contentShape(.focusEffect, shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { isPointerOver = $0 }
        }

        private var background: Color {
            if configuration.isPressed { return Palette.code }
            return (isPointerOver || isFocused) && isEnabled ? Palette.bubble : .clear
        }
    }
}
