import Foundation

/// Matches an installer's file name against installed app names. Only an exact match counts once
/// version, architecture and separators are gone.
enum InstallerName {
    private static let noise: Set<String> = [
        "arm64", "aarch64", "x64", "x86", "amd64", "intel", "silicon", "apple", "universal", "darwin",
        "mac", "macos", "osx", "installer", "setup", "latest",
    ]

    static func match(_ file: String, apps: [String]) -> String? {
        var words = words((file as NSString).deletingPathExtension.lowercased()
            .replacingOccurrences(of: "x86_64", with: "x86"))
        while let last = words.last, noise.contains(last) || isVersion(last) { words.removeLast() }
        let wanted = words.joined()
        guard wanted.count >= 3 else { return nil }
        return apps.first { self.words($0.lowercased()).joined() == wanted }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func isVersion(_ word: String) -> Bool {
        let digits = word.hasPrefix("v") ? word.dropFirst() : Substring(word)
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }
}
