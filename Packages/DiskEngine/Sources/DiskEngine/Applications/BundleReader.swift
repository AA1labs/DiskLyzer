import Foundation
import CoreServices
import Security

/// What the system knows about an app beyond its files. Tests replace it.
public struct AppMetadata: Sendable {
    let entitledGroups: @Sendable (String) -> [String]
    let lastUsed: @Sendable (String) -> Date?

    public init(entitledGroups: @escaping @Sendable (String) -> [String],
                lastUsed: @escaping @Sendable (String) -> Date?) {
        self.entitledGroups = entitledGroups
        self.lastUsed = lastUsed
    }

    public static let system = AppMetadata(entitledGroups: signedGroups, lastUsed: spotlightLastUsed)

    /// The app groups in the code signature of the bundle at `path`.
    private static func signedGroups(_ path: String) -> [String] {
        var code: SecStaticCode?
        let url = URL(fileURLWithPath: path) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &code) == errSecSuccess, let code else { return [] }
        var found: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &found) == errSecSuccess,
              let info = found as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    private static func spotlightLastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

/// Reads inside one app bundle. Nothing that a link leads out of the bundle to is read.
struct BundleReader {
    let path: String

    private static let nested: Set<String> = ["app", "appex", "xpc", "systemextension"]

    func info() -> [String: Any]? { info(of: path) }

    private func info(of bundle: String) -> [String: Any]? {
        if let found = plist(bundle + "/Contents/Info.plist") { return found }
        // An iOS app keeps its bundle one level down.
        let wrapper = bundle + "/Wrapper"
        let inner = (try? FileManager.default.contentsOfDirectory(atPath: wrapper)) ?? []
        return inner.first { $0.hasSuffix(".app") }.flatMap { plist("\(wrapper)/\($0)/Info.plist") }
    }

    private func plist(_ file: String) -> [String: Any]? {
        guard let real = realPath(file), let home = realPath(path), isPath(real, within: home) else { return nil }
        return readPlist(real)
    }

    /// The bundles inside this one, and the privileged helpers it installs.
    func embedded() throws -> (bundles: [String], identifiers: [String]) {
        var bundles: [String] = []
        var identifiers: Set<String> = []
        var queue = [(folder: path + "/Contents", depth: 0)]
        while let (folder, depth) = queue.popLast() {
            try Task.checkCancellation()
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let child = folder + "/" + name
                if folder.hasSuffix("/Library/LaunchServices") { identifiers.insert(name) }
                guard name != "Resources", isFolder(child) else { continue }
                if Self.nested.contains((name as NSString).pathExtension.lowercased()) {
                    bundles.append(child)
                    if let id = info(of: child)?["CFBundleIdentifier"] as? String { identifiers.insert(id) }
                }
                if depth < 7 { queue.append((child, depth + 1)) }
            }
        }
        return (bundles.sorted(), identifiers.sorted())
    }

    private func isFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}

func realPath(_ path: String) -> String? {
    guard let real = realpath(path, nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
}

/// Reads a property list from a regular file of a sensible size.
func readPlist(_ path: String) -> [String: Any]? {
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 4_000_000,
          let data = FileManager.default.contents(atPath: path) else { return nil }
    return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
}
