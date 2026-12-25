import Foundation

/// What a file name in the user's library says about the app it belongs to.
enum LeftoverName: Equatable {
    /// Apple's or this app's. Never listed.
    case excluded
    /// Not an app identifier, so nothing is guessed from it.
    case plain
    /// `identifier` is without the team and `group.` prefixes.
    case identifier(String, team: String?)

    static func parse(_ name: String) -> LeftoverName {
        let stem = stem(name)
        var parts = stem.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if isOffLimits(parts.map { $0.lowercased() }) { return .excluded }
        var team: String?
        if let first = parts.first, isTeam(first) {
            team = first
            parts.removeFirst()
        }
        if let first = parts.first?.lowercased(), ["group", "groups", "systemgroup"].contains(first) {
            parts.removeFirst()
        }
        return isReverseDNS(parts) ? .identifier(parts.joined(separator: "."), team: team) : .plain
    }

    /// The name without the endings macOS adds to an identifier.
    private static func stem(_ name: String) -> String {
        for suffix in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(suffix) {
            var stem = String(name.dropLast(suffix.count))
            // ByHost preferences end in the identifier of this Mac.
            if let dot = stem.lastIndex(of: "."), UUID(uuidString: String(stem[stem.index(after: dot)...])) != nil {
                stem = String(stem[..<dot])
            }
            return stem
        }
        return name
    }

    private static func isOffLimits(_ parts: [String]) -> Bool {
        let joined = "." + parts.joined(separator: ".") + "."
        // `is.workflow` is Apple's Shortcuts.
        return joined.contains(".com.apple.") || joined.contains(".is.workflow.")
            || parts.contains { $0.contains("disklyzer") }
    }

    static func isTeam(_ part: String) -> Bool {
        part.count == 10 && part.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    private static func isReverseDNS(_ parts: [String]) -> Bool {
        guard parts.count >= 3, (2...6).contains(parts[0].count), parts[0].allSatisfy(\.isLetter)
        else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
    }
}
