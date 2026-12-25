import DiskEngine
import DiskInsight
import SwiftUI

enum Palette {
    static let window = Color(hex: 0x20252B)
    static let panel = Color(hex: 0x282E35)
    static let separator = Color(hex: 0x15191D)
    static let text = Color(hex: 0xEDF1F4)
    static let secondary = Color(hex: 0xAAB4BE)
    /// Text on the light and the flagged colours.
    static let ink = Color(hex: 0x1B2025)
    static let safe = Color(hex: 0x5CCBAA)
    static let checkFirst = Color(hex: 0xF0B955)
    /// The stripes on `checkFirst`, so that colour is not the only signal.
    static let stripe = Color(hex: 0xB9862F)
    /// What is not flagged, alternating by depth.
    static let plain = Color(hex: 0x454E59)
    static let plainDeeper = Color(hex: 0x39414B)
    static let button = Color(hex: 0x343C45)
    static let buttonHover = Color(hex: 0x414B56)
    static let buttonPressed = Color(hex: 0x2A3138)
    static let lightPressed = Color(hex: 0xC9D0D7)
    static let destructive = Color(hex: 0xFFABA4)
    /// Selection, checkboxes and pickers, in place of the system's blue. White on it reads well.
    static let accent = Color(hex: 0x66788C)
    static let hidden = Color(red: 0.62, green: 0.42, blue: 0.86)
    static let free = Color(white: 0.55)
    static let sheet = Color(hex: 0x2A3038)
    static let field = Color(hex: 0x1B2025)
    static let bubble = Color.white.opacity(0.08)
    static let code = Color.black.opacity(0.25)

    static func plain(depth: Int) -> Color { depth % 2 == 1 ? plain : plainDeeper }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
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
        case .safe: Palette.safe
        case .checkFirst: Palette.checkFirst
        case .keep: Palette.secondary
        }
    }
}
