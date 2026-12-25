import SwiftUI

/// The app's buttons: dark, or light with dark text for the main action of an area.
struct AppButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        AppButtonFace(configuration: configuration, isProminent: isProminent)
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static var app: AppButtonStyle { AppButtonStyle() }
    static var appProminent: AppButtonStyle { AppButtonStyle(isProminent: true) }
}

private struct AppButtonFace: View {
    let configuration: ButtonStyle.Configuration
    let isProminent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        configuration.label
            .font(size == .small || size == .mini ? .callout : .body)
            .fontWeight(isProminent ? .semibold : .regular)
            .foregroundStyle(text)
            .padding(.horizontal, size == .small || size == .mini ? 9 : 13)
            .padding(.vertical, 2)
            .frame(minHeight: height)
            .background(fill, in: shape)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { isHovered = $0 }
    }

    private var height: CGFloat {
        switch size {
        case .small, .mini: 22
        case .large, .extraLarge: 32
        default: 28
        }
    }

    /// A destructive button colours its own label, which keeps the red of its role.
    private var text: Color { isProminent ? Palette.ink : Palette.text }

    private var fill: Color {
        let isLit = isHovered && isEnabled
        if isProminent {
            return configuration.isPressed ? Palette.lightPressed : isLit ? .white : Palette.text
        }
        return configuration.isPressed ? Palette.buttonPressed : isLit ? Palette.buttonHover : Palette.button
    }
}

/// A link, underlined so that it is not taken for plain text.
struct LinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .underline()
            .foregroundStyle(Palette.text)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}
