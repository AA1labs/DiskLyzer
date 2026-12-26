import MetalKit
import SwiftUI

/// The animation for anything that takes a while. The text beside it says what is going on.
struct FinView: View {
    static let height: CGFloat = 390

    let kind: FinKind
    @State private var isSeen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let renderer = FinRenderer.shared {
                Surface(renderer: renderer, kind: kind, isSeen: isSeen, heldAt: heldAt)
                    .background(WindowVisibility(isVisible: $isSeen))
            } else {
                ProgressView()
            }
        }
        .accessibilityHidden(true)
    }

    /// The moment of the one still picture, or nil while it moves.
    private var heldAt: Double? {
        #if DEBUG
        if let time = LaunchOptions.value("--at").flatMap(Double.init) { return time }
        #endif
        return reduceMotion ? FinCanvas.stillTime : nil
    }

    private struct Surface: NSViewRepresentable {
        let renderer: FinRenderer
        let kind: FinKind
        let isSeen: Bool
        let heldAt: Double?

        func makeNSView(context: Context) -> FinCanvas { FinCanvas(renderer: renderer) }

        func updateNSView(_ view: FinCanvas, context: Context) {
            view.take(kind: kind, isSeen: isSeen, heldAt: heldAt)
        }

        static func dismantleNSView(_ view: FinCanvas, coordinator: ()) { view.isPaused = true }
    }
}

/// Redrawn by the display's clock, and only while it can be seen.
final class FinCanvas: MTKView {
    /// A moment at which every pattern shows something.
    static let stillTime = 2.4

    private let renderer: FinRenderer
    private var kind = FinKind.scan
    private var heldAt: Double?
    private let began = CACurrentMediaTime()

    var time: Double { heldAt ?? CACurrentMediaTime() - began }
    var shownKind: FinKind { kind }

    init(renderer: FinRenderer) {
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = FinRenderer.colorFormat
        depthStencilPixelFormat = FinRenderer.depthFormat
        sampleCount = FinRenderer.samples
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        preferredFramesPerSecond = 60
        isPaused = true
        enableSetNeedsDisplay = true
        layer?.isOpaque = false
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Not used from a nib") }

    func take(kind: FinKind, isSeen: Bool, heldAt: Double?) {
        self.kind = kind
        self.heldAt = heldAt
        let isMoving = isSeen && heldAt == nil
        enableSetNeedsDisplay = !isMoving
        isPaused = !isMoving
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // Nothing is worked out for a picture that nobody can see.
        guard let window, window.occlusionState.contains(.visible), !visibleRect.isEmpty,
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = renderer.commands(kind, time: time, width: bounds.width, height: bounds.height,
                                               pass: pass) else { return }
        commands.present(drawable)
        commands.commit()
        #if DEBUG
        DebugFins.framesDrawn += 1
        #endif
    }
}
