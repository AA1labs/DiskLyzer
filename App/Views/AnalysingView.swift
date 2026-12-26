import SwiftUI

/// The one large animation for anything that takes a while: rings like the chart's with a highlight
/// going round, what was found in the middle, and what is being looked at below.
struct AnalysingView: View {
    let now: Analysing
    let tool: Tool
    /// A check that ends sooner shows nothing, instead of a flash.
    var delay = Duration.milliseconds(400)
    var stopLabel = "Stop"
    var stop: (() -> Void)?

    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 16) {
                ZStack {
                    AnalysingRing(fraction: now.fraction, isStill: isStill)
                    centre
                }
                .frame(width: AnalysingRing.side, height: AnalysingRing.side)
                texts
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(now.spoken)
            .accessibilityAddTraits(.updatesFrequently)
            if let stop {
                Button("Stop", action: stop).accessibilityLabel(stopLabel)
            }
        }
        .padding(20)
        .opacity(isShown || delay == .zero ? 1 : 0)
        .task {
            try? await Task.sleep(for: delay)
            withAnimation(isStill ? nil : .easeIn(duration: 0.2)) { isShown = true }
        }
    }

    private var isStill: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--still") { return true }
        #endif
        return reduceMotion
    }

    @ViewBuilder private var centre: some View {
        if let figure = now.figure {
            VStack(spacing: 0) {
                Text(figure).font(.system(size: 34, weight: .light)).monospacedDigit()
                    .contentTransition(isStill ? .identity : .numericText())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(now.note).font(.callout).foregroundStyle(Palette.secondary)
            }
            .frame(width: AnalysingRing.hole - 16)
            .animation(isStill ? nil : .default, value: figure)
        } else {
            Image(tool.icon).resizable().scaledToFit().frame(width: 56, height: 56)
                .foregroundStyle(Palette.secondary)
        }
    }

    /// Each line keeps its height, so that nothing jumps.
    private var texts: some View {
        VStack(spacing: 4) {
            Text(now.title).font(.title2.weight(.light))
            if now.hasPlaces {
                Text(now.place ?? " ").font(.callout).foregroundStyle(Palette.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(height: 18)
            }
            Text(now.count ?? " ").font(.callout).monospacedDigit().frame(height: 18)
        }
        .frame(maxWidth: 380)
    }
}

/// The new content fades in over the animation, and back.
struct AnalysingSwap<Content: View>: View {
    let isBusy: Bool
    let busy: AnalysingView?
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
