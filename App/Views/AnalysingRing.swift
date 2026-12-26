import AppKit
import SwiftUI

/// Two rings of rounded segments. The outer one fills with the progress, and a soft highlight goes
/// round whether or not anything moved.
struct AnalysingRing: View {
    static let side: CGFloat = 212
    /// The width of the free middle.
    static let hole: CGFloat = 158

    private static let outer = Band(radius: 100, width: 11, turn: -90,
                                    shares: [0.22, 0.14, 0.09, 0.18, 0.12, 0.25])
    private static let inner = Band(radius: 85, width: 10, turn: -40, shares: [0.35, 0.2, 0.3, 0.15])

    let fraction: Double?
    let isStill: Bool
    @State private var isSeen = true

    var body: some View {
        ZStack {
            Segments(band: Self.outer).fill(Palette.plainDeeper)
            Segments(band: Self.outer, upTo: fraction ?? 0).fill(Palette.secondary.opacity(0.75))
                .animation(isStill ? nil : .easeOut(duration: 0.3), value: fraction)
            Segments(band: Self.inner).fill(Palette.plain)
            if !isStill && isSeen { Highlight().mask(rings) }
        }
        .background(WindowVisibility(isVisible: $isSeen))
        .accessibilityHidden(true)
    }

    private var rings: some View {
        ZStack {
            Segments(band: Self.outer)
            Segments(band: Self.inner)
        }
    }

    struct Band {
        let radius, width: CGFloat
        /// Where the first segment starts, in degrees.
        let turn: Double
        let shares: [Double]
    }

    /// The segments of one band, cut off at a share of the whole turn.
    private struct Segments: Shape {
        let band: Band
        var upTo = 1.0

        var animatableData: Double {
            get { upTo }
            set { upTo = newValue }
        }

        func path(in rect: CGRect) -> Path {
            // Room for the rounded ends and a gap between two segments.
            let trim = Double((band.width / 2 + 2) / band.radius) * 180 / .pi
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            var path = Path()
            var start = 0.0
            for share in band.shares {
                let end = min(start + share, upTo)
                let from = start * 360 + trim
                let to = end * 360 - trim
                start += share
                guard end > 0, to > from else { continue }
                var arc = Path()
                arc.addArc(center: centre, radius: band.radius, startAngle: .degrees(band.turn + from),
                           endAngle: .degrees(band.turn + to), clockwise: false)
                path.addPath(arc.strokedPath(StrokeStyle(lineWidth: band.width, lineCap: .round)))
            }
            return path
        }
    }
}

/// Only this turns, so that nothing else is drawn again for each frame.
private struct Highlight: View {
    @State private var isTurned = false

    var body: some View {
        Circle()
            .fill(AngularGradient(stops: [
                .init(color: .clear, location: 0.55), .init(color: .white.opacity(0.45), location: 0.92),
                .init(color: .clear, location: 1),
            ], center: .center))
            .rotationEffect(.degrees(isTurned ? 360 : 0))
            .animation(.linear(duration: 2.4).repeatForever(autoreverses: false), value: isTurned)
            .onAppear { isTurned = true }
    }
}

/// Whether any of the window can be seen, so that the animation stops while it cannot.
private struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.changed = { if isVisible != $0 { isVisible = $0 } }
    }

    final class Watcher: NSView {
        var changed: (Bool) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let centre = NotificationCenter.default
            centre.removeObserver(self)
            guard let window else { return }
            centre.addObserver(self, selector: #selector(look),
                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }

        @objc private func look() {
            guard let window else { return }
            changed(window.occlusionState.contains(.visible))
        }
    }
}
