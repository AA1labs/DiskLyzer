import SwiftUI

extension View {
    /// Shows the animation in place of this view while `now` is set. The view stays underneath, so that
    /// it keeps its scroll position, and a change that is over at once shows nothing.
    func analysingCover(_ now: Analysing?) -> some View { modifier(AnalysingCover(now: now)) }
}

private struct AnalysingCover: ViewModifier {
    let now: Analysing?
    @State private var isDue = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isCovered = isDue && now != nil
        ZStack {
            content
                .opacity(isCovered ? 0 : 1)
                .allowsHitTesting(!isCovered)
                .accessibilityHidden(isCovered)
            if isCovered, let now {
                AnalysingView(now: now, delay: .zero)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isCovered)
        .task(id: now != nil) {
            isDue = false
            guard now != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { isDue = true }
        }
    }
}
