import SwiftUI

/// The large block at the top: a name, one big figure, a bar, a line and the buttons.
struct DiskBlock<Bar: View, Caption: View, Buttons: View>: View {
    let name: String
    let figure: String
    let note: String
    @ViewBuilder let bar: Bar
    @ViewBuilder let caption: Caption
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).font(.title2.weight(.light)).foregroundStyle(Palette.secondary)
                .lineLimit(1).truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // Large digits carry space on their left, which would read as an indent.
                Text(figure).font(.system(size: 48, weight: .light)).padding(.leading, -2)
                Text(note).font(.title3.weight(.light)).foregroundStyle(Palette.secondary)
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            bar.frame(height: 12)
            caption.font(.caption).foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 16) { buttons }
                .controlSize(.large)
        }
    }
}

struct UsedBar: View {
    let share: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(share > 0.9 ? .red : Palette.secondary)
                .frame(width: space.size.width * min(max(share, 0), 1))
        }
        .background(Palette.button)
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel("Used space")
        .accessibilityValue(share.formatted(.percent.precision(.fractionLength(0))))
    }
}
