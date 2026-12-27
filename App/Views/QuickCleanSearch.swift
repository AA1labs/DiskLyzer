import SwiftUI

/// What can be freed, above the list, with what the search came to.
struct QuickCleanSearch: View {
    let quick: QuickCleanModel

    var body: some View {
        if !quick.isFinding, quick.removing == nil {
            VStack(alignment: .leading, spacing: 4) {
                if !(quick.safeRows.isEmpty && quick.cacheRows.isEmpty) {
                    Text(quick.headline).font(.system(size: 34, weight: .light)).monospacedDigit()
                        .accessibilityAddTraits(.isHeader)
                    if let more = quick.moreLine { Text(more).foregroundStyle(Palette.secondary) }
                }
                if let summary = quick.summary {
                    Text(summary).font(.callout).foregroundStyle(Palette.secondary)
                }
            }
        }
    }
}
