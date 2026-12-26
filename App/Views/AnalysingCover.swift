import SwiftUI

extension View {
    /// Shows the animation in place of this view while `now` is set. The view stays underneath, so that
    /// it keeps its scroll position. With a delay, a change that is over at once shows nothing. Once
    /// shown, it stays for `atLeast`, so that it can be read.
    func analysingCover(_ now: Analysing?, delay: Duration = .milliseconds(400),
                        atLeast: Duration = .zero) -> some View {
        modifier(AnalysingCover(now: now, delay: delay, atLeast: atLeast))
    }
}

private struct AnalysingCover: ViewModifier {
    let now: Analysing?
    let delay: Duration
    let atLeast: Duration
    /// The last thing shown, for the moment after it is over.
    @State private var last: Analysing?
    @State private var shownAt: ContinuousClock.Instant?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = shownAt == nil ? nil : now ?? last
        ZStack {
            content
                .opacity(shown == nil ? 1 : 0)
                .allowsHitTesting(shown == nil)
                .accessibilityHidden(shown != nil)
            if let shown {
                AnalysingView(now: shown, delay: .zero)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: shown == nil)
        .onChange(of: now, initial: true) { _, new in if let new { last = new } }
        .task(id: now != nil) { await update() }
    }

    private func update() async {
        if now != nil {
            guard shownAt == nil else { return }
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { shownAt = .now }
        } else if let shownAt {
            try? await Task.sleep(until: shownAt + atLeast, clock: .continuous)
            if !Task.isCancelled { self.shownAt = nil }
        }
    }
}
