import SwiftUI

/// What the search came to.
struct QuickCleanSearch: View {
    let quick: QuickCleanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !quick.isFinding, quick.removing == nil, let summary = quick.summary {
                Text(summary).font(.callout).foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: 680, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
    }
}
