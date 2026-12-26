import CoreGraphics
import Testing
import simd
@testable import DiskLyzer

/// The reference values come from the formulas of the approved design, with its random numbers in
/// 32 bits as a graphics chip works them out.
@Suite struct FinMotionTests {
    private static let references: [(FinKind, Int, Int, Double, Double, Double)] = [
        (.scan, 0, 0, 1.5, 0.31000, 0.00001), (.scan, 37, 2, 3.1, 0.38311, 0.00000),
        (.scan, 100, 4, 5.2, 0.61311, 0.58489),
        (.quickClean, 0, 0, 1.5, 0.15474, 0.00000), (.quickClean, 37, 2, 3.1, 0.71459, 0.00003),
        (.quickClean, 70, 3, 5.2, 0.40830, 0.00000),
        (.trash, 0, 0, 1.5, 0.06002, 0.00002), (.trash, 37, 2, 3.1, 0.11536, 0.05223),
        (.trash, 100, 4, 5.2, 0.13634, 0.00000),
        (.largeFiles, 3, 0, 1.5, 0.38564, 0), (.largeFiles, 37, 2, 3.1, 1.05535, 1),
        (.largeFiles, 100, 4, 5.2, 0.34097, 0), (.largeFiles, 81, 1, 3.1, 0.84338, 1),
        (.duplicates, 72, 0, 0.1, 0.48307, 0.83667), (.duplicates, 37, 2, 3.1, 0.56303, 0.15358),
        (.duplicates, 100, 4, 5.2, 0.36641, 0.00000),
        (.applications, 0, 0, 1.5, 0.03000, 0.00000), (.applications, 37, 2, 3.1, 0.03000, 0.00000),
        (.applications, 100, 4, 5.2, 0.23000, 0.00000),
        (.leftovers, 1, 0, 1.5, 0.03500, 0.00000), (.leftovers, 37, 2, 3.1, 0.03500, 0.00000),
        (.leftovers, 100, 4, 5.2, 0.51455, 0.00006),
        (.installers, 0, 0, 1.5, 0.85000, 0.04007), (.installers, 37, 2, 3.1, 0.85000, 0.00361),
        (.installers, 100, 1, 5.2, 0.76779, 0.00000),
    ]

    @Test func bladesRiseAsInTheDesign() {
        for (kind, blade, ring, time, height, highlight) in Self.references {
            let rise = FinMotion.rise(kind, angle: FinMotion.angle(blade), ring: ring, time: time)
            #expect(abs(rise.height - height) < 0.02, "\(kind) \(blade) \(ring) \(time): \(rise.height)")
            #expect(abs(rise.highlight - highlight) < 0.02, "\(kind) \(blade) \(ring) \(time): \(rise.highlight)")
        }
    }

    @Test func theFourTallSectorsOfLargeFilesAreThoseOfTheDesign() {
        let tall = (0..<18).filter { sector in
            FinMotion.rise(.largeFiles, angle: FinMotion.angle(sector * 8 + 4), ring: 0, time: 0).highlight == 1
        }
        #expect(tall == [4, 6, 10, 14])
    }

    @Test func heightsAreFiniteAndNeverNegative() {
        for kind in FinKind.allCases {
            for time in stride(from: 0.0, to: 30, by: 0.37) {
                for rise in FinMotion.rises(kind, time: time) {
                    #expect(rise.height.isFinite && rise.height >= 0 && rise.height <= FinMotion.tallest)
                    #expect(rise.highlight.isFinite && rise.highlight >= 0 && rise.highlight <= 1.01)
                }
            }
        }
    }

    /// The design itself jumps for the sweeping front of Scan and Quick Clean, and where the two
    /// halves of Duplicates start again. The other five loop without a step.
    @Test(arguments: [FinKind.trash, .largeFiles, .applications, .leftovers, .installers])
    func loopsWithoutAJump(kind: FinKind) {
        var last = FinMotion.rises(kind, time: 0)
        for frame in 1...(60 * 30) {
            let next = FinMotion.rises(kind, time: Double(frame) / 60)
            let step = zip(last, next).map { abs($0.height - $1.height) }.max() ?? 0
            #expect(step < 0.2, "\(kind) at \(Double(frame) / 60): \(step)")
            last = next
        }
    }

    @Test(arguments: [(1128.0, 390.0), (480, 260), (300, 390), (900, 140), (200, 200)])
    func noBladeLeavesThePicture(width: Double, height: Double) {
        let camera = FinCamera.matrix(width: width, height: height)
        var far = simd_float4(repeating: 0)
        for blade in 0..<FinMotion.blades {
            for ring in [0, FinMotion.rings - 1] {
                for corner in FinCamera.corners(blade: blade, ring: ring, height: FinMotion.tallest) {
                    let point = camera * simd_float4(corner, 1)
                    far = simd_max(far, simd_abs(point))
                    #expect(point.z >= 0 && point.z <= 1)
                }
            }
        }
        #expect(far.x <= 1 && far.y <= 1, "\(far)")
    }
}
