import Foundation

/// The tool whose pattern the ring of blades shows.
enum FinKind: CaseIterable, Sendable {
    case scan, quickClean, trash, largeFiles, duplicates, applications, leftovers, installers
}

/// How high each blade stands and how yellow it is, at any moment. The ring is the same on every
/// screen, and only this differs. The formulas and figures are those of the approved design.
enum FinMotion {
    static let blades = 144
    static let rings = 5
    /// No pattern raises a blade higher, so the camera leaves room for this much.
    static let tallest = 1.52
    /// A full turn as the design writes it, a touch short of two pi.
    private static let turn = 6.28318

    struct Rise: Equatable, Sendable {
        let height: Double
        let highlight: Double
    }

    /// Nudged off zero, so that no blade sits exactly on the edge of a sector.
    static func angle(_ blade: Int) -> Double { Double(blade) / Double(blades) * .pi * 2 + 1e-4 }

    /// Every blade, ring by ring.
    static func rises(_ kind: FinKind, time: Double) -> [Rise] {
        (0..<rings).flatMap { ring in
            (0..<blades).map { rise(kind, angle: angle($0), ring: ring, time: time) }
        }
    }

    static func rise(_ kind: FinKind, angle: Double, ring: Int, time: Double) -> Rise {
        let q = Double(ring)
        return switch kind {
        case .scan: scan(angle, q, time)
        case .quickClean: quickClean(angle, q, time)
        case .trash: trash(q, time)
        case .largeFiles: largeFiles(angle, q, time)
        case .duplicates: duplicates(angle, q, time)
        case .applications: applications(angle, time)
        case .leftovers: leftovers(angle, q, time)
        case .installers: installers(angle, q, time)
        }
    }

    // MARK: The eight patterns

    private static func scan(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let k = pow(1 - fract((a - t * 0.75) / turn), 7)
        let wave = 0.5 + 0.5 * sin(a * 3 + q * 1.3) * sin(a * 5 - q * 0.7)
        return Rise(height: 0.1 + 0.42 * wave + k * 0.55, highlight: k)
    }

    private static func quickClean(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let w = fract((a - t * 0.75) / turn)
        let n = hash(segment(a, of: Double(blades), shift: 0.5) + q * 37)
        let height = 0.05 + n * 0.85 * smoothstep(0.45, 1, w)
        let glow = bell(w, 0.035) + bell(1 - w, 0.035)
        return Rise(height: height + glow * 0.25, highlight: glow)
    }

    private static func trash(_ q: Double, _ t: Double) -> Rise {
        let c = fract(q / 5 + t * 0.26)
        let k = pow(0.5 + 0.5 * cos(c * turn), 5)
        return Rise(height: 0.06 + k * (0.25 + 0.14 * (4 - q)), highlight: k * smoothstep(3.4, 0.6, q))
    }

    /// How tall each of the eighteen sectors of Large Files is. These are the random numbers the
    /// design's graphics chip drew, which decide the four tall ones. They cannot be worked out here,
    /// since each chip rounds such large sines in its own way.
    private static let sectors = [
        0.6016, 0.0728, 0.5430, 0.7227, 0.9414, 0.4922, 0.8828, 0.8086, 0.2012,
        0.2344, 0.8418, 0.4453, 0.6953, 0.0054, 0.8359, 0.4043, 0.3633, 0.6758,
    ]

    private static func largeFiles(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let n = segment(a, of: 18)
        let random = sectors[Int(n) % sectors.count]
        let height = 0.07 + pow(random, 3) * (1.35 + 0.1 * sin(t * 1.1 + n)) * (1 - q * 0.09)
        return Rise(height: height, highlight: random >= 0.82 ? 1 : 0)
    }

    private static func duplicates(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let mirrored = abs(a - turn * 0.5)
        let n = hash(segment(mirrored, of: Double(blades), shift: 0.5) * 1.7 + q * 19)
        let k = bell(mirrored - wrap(t * 0.55, 3.7), 0.13)
        return Rise(height: 0.1 + n * 0.55 + k * 0.35, highlight: k)
    }

    private static func applications(_ a: Double, _ t: Double) -> Rise {
        let n = segment(a, of: 12)
        let gap = abs(fract(a / turn * 12) - 0.5)
        let k = wrap(t * 1.3 - n, 12)
        let lift = ease(k / 0.8) * (1 - ease((k - 1.4) / 2.2))
        let solid: Double = gap < 0.38 ? 1 : 0
        return Rise(height: solid * (0.2 + 0.55 * lift) + 0.03, highlight: solid * lift)
    }

    private static func leftovers(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let r = hash(segment(a, of: Double(blades), shift: 0.5) * 1.9 + q * 53)
        let keep: Double = r >= 0.9 ? 1 : 0
        let k = pow(0.5 + 0.5 * sin(t * 1.2 - a * 2), 6)
        let stray = 0.32 + 0.3 * r * k + 0.2 * fract(r * 31)
        return Rise(height: 0.035 + (stray - 0.035) * keep, highlight: keep * k)
    }

    private static func installers(_ a: Double, _ q: Double, _ t: Double) -> Rise {
        let c = wrap(t, 7) / 7
        let front = c * 1.5 - q * 0.13 - a / turn * 0.12
        let up = ease(front / 0.22) * (1 - ease((c - 0.9) / 0.1))
        let down = ease((c - 0.7) / 0.14)
        return Rise(height: 0.05 + up * 0.8 * (1 - 0.6 * down), highlight: bell(front - 0.16, 0.09) * up)
    }

    // MARK: The shading language's helpers

    /// Which of `count` equal sectors an angle is in.
    private static func segment(_ a: Double, of count: Double, shift: Double = 0) -> Double {
        (a / turn * count + shift).rounded(.down)
    }

    /// A number from 0 to 1 that looks random. In 32 bits, as the design's shader works it out.
    private static func hash(_ n: Double) -> Double {
        let value = sin(Float(n) * 127.1 + 3.7) * 43758.5
        return Double(value - value.rounded(.down))
    }

    private static func fract(_ x: Double) -> Double { x - x.rounded(.down) }
    private static func wrap(_ x: Double, _ length: Double) -> Double { x - length * (x / length).rounded(.down) }
    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    private static func bell(_ x: Double, _ width: Double) -> Double { exp(-x * x / (width * width)) }

    private static func ease(_ x: Double) -> Double {
        let c = clamp(x)
        return c * c * c * (c * (c * 6 - 15) + 10)
    }

    private static func smoothstep(_ from: Double, _ to: Double, _ x: Double) -> Double {
        let c = clamp((x - from) / (to - from))
        return c * c * (3 - 2 * c)
    }
}
