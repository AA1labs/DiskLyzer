import DiskEngine
import SwiftUI

/// What stayed in the Trash only because it belongs to the system, and the way to delete it.
struct NeedsFinder: View {
    let report: TrashReport
    let trash: TrashModel
    @State private var showsNames = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(report.finderTitle).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(report.finderReason).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Empty with Finder...") { trash.askFinder() }.buttonStyle(.appProminent)
                Button("Close") { trash.cancel() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(showsNames ? "Hide Names" : "Show Names") { showsNames.toggle() }.buttonStyle(LinkStyle())
            }
            .padding(.top, 4)
            if showsNames { names }
        }
    }

    private var names: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(report.needsPassword) { item in
                    Text(DisplayText.escaped(item.name)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(CGFloat(report.needsPassword.count) * 21, 180))
    }
}
