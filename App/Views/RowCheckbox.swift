import SwiftUI

/// The box of every row that can be ticked: centred on the whole row, which is all clickable.
struct RowCheckboxStyle: ToggleStyle {
    var spacing: CGFloat = 10
    /// Where the rest of the row does something else, only the box ticks.
    var boxOnly = false
    /// Draws a dash, for a box that stands for several of which only some are ticked.
    var isMixed = false

    func makeBody(configuration: Configuration) -> some View {
        RowCheckboxFace(configuration: configuration, spacing: spacing, boxOnly: boxOnly, isMixed: isMixed)
    }
}

extension ToggleStyle where Self == RowCheckboxStyle {
    static var rowCheckbox: RowCheckboxStyle { RowCheckboxStyle() }
}

private struct RowCheckboxFace: View {
    let configuration: ToggleStyle.Configuration
    let spacing: CGFloat
    let boxOnly: Bool
    let isMixed: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .center, spacing: spacing) {
                box
                if !boxOnly { configuration.label.frame(maxWidth: .infinity, alignment: .leading) }
            }
            .contentShape(Rectangle())
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }

    private var box: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        let isFilled = configuration.isOn || isMixed
        return shape.fill(isFilled ? Palette.text : Palette.field)
            .overlay(shape.strokeBorder(isFilled ? Palette.text : Palette.secondary, lineWidth: 1))
            .overlay {
                if isFilled {
                    Image(systemName: configuration.isOn ? "checkmark" : "minus").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.ink)
                }
            }
            .frame(width: 16, height: 16)
            .opacity(isEnabled ? 1 : 0.35)
            .accessibilityHidden(true)
    }
}

extension View {
    /// An opaque field, as the system's picks up the colour of the wallpaper.
    func appField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Palette.field, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.12)))
    }
}
