import SwiftUI

/// The large block at the top: a name, one big figure, a bar, a line and the buttons.
struct DiskBlock<Bar: View, Caption: View, Buttons: View>: View {
    let name: String
    /// What the disk is, under its name.
    let detail: String
    let figure: String
    let note: String
    @ViewBuilder let bar: Bar
    @ViewBuilder let caption: Caption
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title2.weight(.light))
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text(detail).font(.callout).lineLimit(1)
            }
            .foregroundStyle(Palette.secondary)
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
    /// Under a tenth is free. The text beside the bar says how much.
    let isLow: Bool

    var body: some View {
        GeometryReader { space in
            Capsule().fill(isLow ? Palette.checkFirst : Palette.secondary)
                .frame(width: space.size.width * min(max(share, 0), 1))
        }
        .background(Palette.button)
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel("Used space")
        .accessibilityValue(share.formatted(.percent.precision(.fractionLength(0))))
    }
}
