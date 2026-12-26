import Foundation
import simd

/// The design's view of the ring: from above and to one side, without perspective.
enum FinCamera {
    private static let halfWidth = 3.0
    private static let halfHeight = 2.4
    private static let target = SIMD3<Float>(0, 0.42, 0)
    private static let eye = SIMD3<Float>(12, 11.42, 14)
    private static let near: Float = 0.1
    private static let far: Float = 60
    /// The whole ring is turned a little.
    private static let turn: Float = 0.2

    static let innerRadius: Float = 1.02
    static let ringStep: Float = 0.41
    static let bladeLength: Float = 0.3

    /// From the ring's own space to the picture. The wider or taller the picture, the more room is
    /// left around the ring, so that it is never cut off.
    static func matrix(width: Double, height: Double) -> simd_float4x4 {
        let aspect = max(width, 1) / max(height, 1)
        let vertical = max(halfHeight, halfWidth / aspect)
        let horizontal = vertical * aspect
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        let up = simd_cross(right, forward)
        let x = right / Float(horizontal)
        let y = up / Float(vertical)
        let z = forward / (far - near)
        let view = simd_float4x4(rows: [
            SIMD4(x, -simd_dot(x, target)),
            SIMD4(y, -simd_dot(y, target)),
            SIMD4(z, -simd_dot(z, eye) - near / (far - near)),
            SIMD4(0, 0, 0, 1),
        ])
        let (c, s) = (cos(turn), sin(turn))
        let turned = simd_float4x4(rows: [
            SIMD4(c, 0, s, 0), SIMD4(0, 1, 0, 0), SIMD4(-s, 0, c, 0), SIMD4(0, 0, 0, 1),
        ])
        return view * turned
    }

    /// The eight corners of one blade, as the shader places them.
    static func corners(blade: Int, ring: Int, height: Double) -> [SIMD3<Float>] {
        let angle = Float(FinMotion.angle(blade))
        let radius = innerRadius + Float(ring) * ringStep
        let thick = 0.016 + 0.0045 * Float(ring)
        return [-0.5, 0.5].flatMap { (along: Float) in
            [0, Float(height)].flatMap { y in
                [-0.5, 0.5].map { (across: Float) in
                    let x = radius + along * bladeLength
                    let z = across * thick
                    return SIMD3(cos(angle) * x - sin(angle) * z, y, sin(angle) * x + cos(angle) * z)
                }
            }
        }
    }
}
