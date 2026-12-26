import SwiftUI

/// The one layout for anything that takes a while: the ring of blades, what is going on, the figure,
/// a thin bar and the buttons, all centred.
struct AnalysingView<Buttons: View>: View {
    let now: Analysing
    /// A check that ends sooner shows nothing, instead of a flash.
    var delay = Duration.milliseconds(400)
    @ViewBuilder let buttons: Buttons

    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            FinView(kind: now.kind)
                .frame(maxWidth: .infinity, minHeight: 120, idealHeight: 260, maxHeight: FinView.height)
            VStack(spacing: 0) {
                texts
                bar
            }
            // The picture has room under the ring, which the title moves into.
            .padding(.top, -24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(now.title)
            .accessibilityValue(now.spokenValue)
            .accessibilityAddTraits(.updatesFrequently)
            buttons
        }
        .padding(20)
        .opacity(isShown || delay == .zero ? 1 : 0)
        .task {
            try? await Task.sleep(for: delay)
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { isShown = true }
        }
    }

    /// Each line keeps its height, so that nothing jumps.
    private var texts: some View {
        VStack(spacing: 0) {
            Text(now.title).font(.system(size: 22, weight: .light)).foregroundStyle(Palette.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(height: 32)
            Text(now.figure ?? " ").font(.system(size: 46, weight: .thin)).monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 54)
                .animation(reduceMotion ? nil : .default, value: now.figure)
        }
    }

    /// Room is kept without a known share, but no bar is drawn.
    private var bar: some View {
        ZStack(alignment: .leading) {
            if let fraction = now.fraction {
                Rectangle().fill(Palette.button)
                Rectangle().fill(Palette.checkFirst).frame(width: 220 * fraction)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: fraction)
            }
        }
        .frame(width: 220, height: 4)
        .clipShape(Capsule())
        .padding(.top, 10)
        .padding(.bottom, 16)
    }
}

extension AnalysingView where Buttons == AnalysingStop {
    init(now: Analysing, delay: Duration = .milliseconds(400), stopLabel: String = "Stop",
         stop: (() -> Void)? = nil) {
        self.init(now: now, delay: delay) { AnalysingStop(label: stopLabel, stop: stop) }
    }
}

struct AnalysingStop: View {
    let label: String
    let stop: (() -> Void)?

    var body: some View {
        // Without a way to stop, the room stays so that the ring does not move when one screen
        // follows another.
        if let stop {
            Button("Stop", action: stop).controlSize(.large).accessibilityLabel(label)
        } else {
            Button("Stop") {}.controlSize(.large).hidden()
        }
    }
}

/// The new content fades in over the animation, and back.
struct AnalysingSwap<Content: View>: View {
    let isBusy: Bool
    let busy: AnalysingView<AnalysingStop>?
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isBusy, let busy {
                busy.frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            } else {
                content.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isBusy)
    }
}
