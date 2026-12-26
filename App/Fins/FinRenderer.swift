import AppKit
import Metal
import SwiftUI
import simd

/// Draws the ring of blades with Metal. There is one for the app.
@MainActor final class FinRenderer {
    /// Nil where there is no graphics chip to use, or it will not take the shader.
    static let shared = FinRenderer()

    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let depthFormat = MTLPixelFormat.depth32Float
    static let samples = 4

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let colors: (sun: SIMD4<Float>, ink: SIMD4<Float>, faint: SIMD4<Float>)

    private struct Uniforms {
        let camera: simd_float4x4
        let sun, ink, faint, ring: SIMD4<Float>
    }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: FinShader.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "finVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "finFragment")
            descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            descriptor.rasterSampleCount = Self.samples
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("The animation is off: %@", error.localizedDescription)
            return nil
        }
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .less
        test.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: test) else { return nil }
        self.depth = depth
        self.device = device
        self.queue = queue
        colors = (Self.light(NSColor(Palette.checkFirst)), Self.light(Self.ink), Self.light(Self.faint))
    }

    private static let ink = NSColor(srgbRed: 0xC3 / 255, green: 0xCC / 255, blue: 0xD5 / 255, alpha: 1)
    private static let faint = NSColor(srgbRed: 0x4B / 255, green: 0x57 / 255, blue: 0x64 / 255, alpha: 1)

    /// The colour as an amount of light, which is what the shader mixes.
    private static func light(_ color: NSColor) -> SIMD4<Float> {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return SIMD4(linear(srgb.redComponent), linear(srgb.greenComponent), linear(srgb.blueComponent), 1)
    }

    private static func linear(_ part: CGFloat) -> Float {
        Float(part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4))
    }

    /// One picture of the ring into `pass`. The caller commits it.
    func commands(_ kind: FinKind, time: Double, width: Double, height: Double,
                  pass: MTLRenderPassDescriptor) -> MTLCommandBuffer? {
        let rises = FinMotion.rises(kind, time: time).map { SIMD2(Float($0.height), Float($0.highlight)) }
        guard let buffer = queue.makeCommandBuffer(),
              let instances = device.makeBuffer(bytes: rises, length: MemoryLayout<SIMD2<Float>>.stride * rises.count),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = Uniforms(
            camera: FinCamera.matrix(width: width, height: height), sun: colors.sun, ink: colors.ink,
            faint: colors.faint, ring: SIMD4(Float(FinMotion.blades), FinCamera.innerRadius,
                                             FinCamera.ringStep, FinCamera.bladeLength))
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setVertexBuffer(instances, offset: 0, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: rises.count)
        encoder.endEncoding()
        return buffer
    }
}
