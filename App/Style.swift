import DiskEngine
import DiskInsight
import SwiftUI

enum Palette {
    static let window = Color(red: 0x2B / 255, green: 0x2C / 255, blue: 0x31 / 255)
    static let separator = Color.black.opacity(0.35)
    static let file = Color(white: 0x7A / 255)
    static let smaller = Color(red: 0x3E / 255, green: 0x3F / 255, blue: 0x44 / 255)
    static let hidden = Color(red: 0.62, green: 0.42, blue: 0.86)
    static let free = Color(white: 0.55)
    static let sheet = Color(red: 0x2F / 255, green: 0x30 / 255, blue: 0x35 / 255)
    /// The breadcrumb's first segment, and the others.
    static let home = Color(red: 0x3F / 255, green: 0x68 / 255, blue: 0xB8 / 255)
    static let crumb = Color(red: 0x42 / 255, green: 0x47 / 255, blue: 0x52 / 255)
    static let field = Color(red: 0x22 / 255, green: 0x23 / 255, blue: 0x27 / 255)
    static let bubble = Color.white.opacity(0.08)
    static let code = Color.black.opacity(0.25)

    /// Vivid hues by angle, lighter with depth.
    static func color(hue: Double, depth: Int) -> Color {
        let step = Double(max(depth - 1, 0))
        return Color(hue: hue, saturation: max(0.36, 0.76 - 0.07 * step), brightness: min(0.98, 0.88 + 0.02 * step))
    }

    static func color(_ block: MapBlock) -> Color {
        switch block.kind {
        case .folder: color(hue: block.hue, depth: block.depth)
        case .file: file
        case .smaller: smaller
        }
    }
}

enum Format {
    /// Decimal units, as Finder counts, with at most one decimal.
    static func bytes(_ value: UInt64, locale: Locale = .current) -> String {
        guard value >= 1000 else { return "\(value) \(value == 1 ? "byte" : "bytes")" }
        var size = Double(value) / 1000
        var units = ["KB", "MB", "GB", "TB", "PB", "EB"][...]
        // 999.95 would round to 1,000.
        while size >= 999.95 && units.count > 1 {
            size /= 1000
            units = units.dropFirst()
        }
        let number = size.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return "\(number) \(units.first ?? "")"
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted()) \(noun)\(value == 1 ? "" : "s")"
    }

    static func age(_ date: Date?) -> String {
        guard let date else { return "Unknown date" }
        return date.formatted(.relative(presentation: .named))
    }
}

extension Verdict {
    var title: String {
        switch self {
        case .safe: "Safe"
        case .checkFirst: "Check first"
        case .keep: "Keep"
        }
    }

    var meaning: String {
        switch self {
        case .safe: "A tool can recreate it. This is a recommendation from names and markers, not a guarantee."
        case .checkFirst: "Look before removing it. It may be costly to get back or may hold state."
        case .keep: "Keep it. Removing it can break macOS or lose data."
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.circle"
        case .checkFirst: "exclamationmark.triangle"
        case .keep: "lock"
        }
    }

    var tint: Color {
        switch self {
        case .safe: .green
        case .checkFirst: .orange
        case .keep: .secondary
        }
    }
}
