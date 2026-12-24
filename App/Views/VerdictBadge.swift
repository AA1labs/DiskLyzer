import DiskEngine
import SwiftUI

/// Text and a symbol, so colour is never the only signal.
struct VerdictBadge: View {
    let verdict: Verdict

    var body: some View {
        Label(verdict.title, systemImage: verdict.symbol)
            .font(.caption)
            .foregroundStyle(verdict.tint)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The local verdict, or that no rule knows the item.
struct OptionalVerdictBadge: View {
    let verdict: Verdict?

    var body: some View {
        if let verdict {
            VerdictBadge(verdict: verdict)
        } else {
            Label("Not recognised", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.yellow)
        }
    }
}
