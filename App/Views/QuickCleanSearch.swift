import SwiftUI

/// How far the search is, or what it came to.
struct QuickCleanSearch: View {
    let quick: QuickCleanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if quick.isFinding {
                searching
            } else if let summary = quick.summary {
                Text(summary).font(.callout).foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
    }

    private var searching: some View {
        let done = quick.search?.done ?? 0
        let total = quick.search?.total ?? 0
        let place = quick.search?.current.map { $0 == "Trash" ? $0 : "~/" + $0 }
        return Group {
            HStack(spacing: 10) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .accessibilityLabel("Search progress")
                Button("Stop") { quick.stop() }.controlSize(.small).accessibilityLabel("Stop looking")
            }
            HStack {
                Text(total == 0 ? "Listing places" : "Checking \(min(done + 1, total)) of \(total) places")
                Spacer()
                Text("\(Format.bytes(quick.foundBytes)) found so far")
            }
            .font(.callout).monospacedDigit()
            Text(place.map(DisplayText.escaped) ?? " ")
                .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}
