import Foundation

/// How strongly one app can be said to own one item.
struct OwnershipClaim: Sendable {
    enum Strength: Sendable {
        /// Good enough to preselect, if no other app claims the item.
        case exact
        /// The name only starts with the app's identifier.
        case prefix
        /// A name or vendor that other software could use as well.
        case guess
    }

    let strength: Strength
    let reason: String
}

struct Candidate: Sendable {
    let location: Location
    /// The program a launch item starts.
    let program: String?
    let name: String
    /// The name without the endings macOS adds to an identifier.
    let stem: String

    init(name: String, location: Location, program: String?) {
        self.name = name.lowercased()
        self.location = location
        self.program = program
        stem = Self.stem(self.name)
    }

    private static func stem(_ name: String) -> String {
        for suffix in [".plist", ".savedstate", ".binarycookies"] where name.hasSuffix(suffix) {
            var stem = String(name.dropLast(suffix.count))
            // ByHost preferences end in the identifier of this Mac.
            if let dot = stem.lastIndex(of: "."), UUID(uuidString: String(stem[stem.index(after: dot)...])) != nil {
                stem = String(stem[..<dot])
            }
            return stem
        }
        return name
    }
}

/// What can identify one app's files, lowercased because the file system ignores case.
struct AppSignature: Sendable {
    let app: InstalledApp
    private let id: String?
    private let embedded: Set<String>
    private let groups: Set<String>
    private let title: String?
    private let vendor: String?

    private static let generic: Set<String> = [
        "agent", "app", "apple", "application", "backup", "browser", "cache", "caches", "chat", "client",
        "cloud", "code", "common", "config", "crash", "crashreporter", "data", "default", "desktop",
        "editor", "electron", "files", "github", "helper", "install", "installer", "launcher", "library",
        "logs", "mail", "manager", "monitor", "music", "notes", "photos", "player", "preferences", "server",
        "service", "settings", "setup", "shared", "studio", "support", "sync", "system", "temp", "tools",
        "uninstaller", "update", "updater", "user", "utility", "video", "viewer",
    ]

    init(_ app: InstalledApp) {
        self.app = app
        // An identifier without a dot is too vague to match anything on.
        id = app.bundleIdentifier.map { $0.lowercased() }.flatMap { $0.contains(".") ? $0 : nil }
        embedded = Set(app.embeddedIdentifiers.map { $0.lowercased() }.filter { $0.contains(".") })
        groups = Set(app.groupIdentifiers.map { $0.lowercased() })
        title = Self.distinctive(app.name.lowercased())
        let parts = id?.split(separator: ".") ?? []
        vendor = parts.count >= 3 ? Self.distinctive(String(parts[1])) : nil
    }

    private static func distinctive(_ name: String) -> String? {
        name.count >= 4 && !generic.contains(name) ? name : nil
    }

    func claim(on item: Candidate) -> OwnershipClaim? {
        let name = item.name
        let isApple = name.hasPrefix("com.apple.") || name.contains(".com.apple.")
        if isApple && id?.hasPrefix("com.apple.") != true { return nil }
        if item.location.kind == .groupContainer { return groupClaim(name).map { shared($0, isApple) } }
        if let program = item.program, isPath(program, within: app.path) {
            return OwnershipClaim(strength: .exact, reason: "Starts a program inside \(app.name).")
        }
        return identifierClaim(item) ?? guessClaim(item)
    }

    /// A group of Apple's can hold the data of software that is not installed as an app.
    private func shared(_ claim: OwnershipClaim, _ isApple: Bool) -> OwnershipClaim {
        guard isApple else { return claim }
        return OwnershipClaim(strength: .guess, reason: "A shared folder that other Apple software may use.")
    }

    private var declared: OwnershipClaim {
        OwnershipClaim(strength: .exact, reason: "A shared folder that \(app.name) declares.")
    }

    private func groupClaim(_ name: String) -> OwnershipClaim? {
        if groups.contains(name) {
            return declared
        }
        guard let id, name == id || name.hasSuffix("." + id) || name.hasPrefix(id + ".") else { return nil }
        return OwnershipClaim(strength: .guess, reason: "Named like \(app.name), which does not declare it.")
    }

    private func identifierClaim(_ item: Candidate) -> OwnershipClaim? {
        let (name, stem, kind) = (item.name, item.stem, item.location.kind)
        let exact = OwnershipClaim(strength: .exact, reason: "Carries the identifier of \(app.name).")
        if stem == id { return exact }
        let isUnderOwn = id.map { stem.hasPrefix($0 + ".") } == true
        if embedded.contains(stem) {
            // A bundled part of another maker is often shipped in several apps.
            if isUnderOwn { return exact }
            return OwnershipClaim(
                strength: .guess, reason: "A part bundled in \(app.name) uses it, and other software may too.")
        }
        if kind == .applicationScripts && groups.contains(name) {
            return shared(declared, name.contains("com.apple."))
        }
        if isUnderOwn {
            return OwnershipClaim(strength: .prefix, reason: "Starts with the identifier of \(app.name).")
        }
        return nil
    }

    private func guessClaim(_ item: Candidate) -> OwnershipClaim? {
        let (name, kind) = (item.name, item.location.kind)
        if kind == .container { return nil }
        if item.stem == title {
            return OwnershipClaim(strength: .guess, reason: "Has the same name as \(app.name).")
        }
        if name == vendor && [.applicationSupport, .caches, .logs].contains(kind) {
            return OwnershipClaim(strength: .guess, reason: "A folder of the maker of \(app.name).")
        }
        return nil
    }
}
