import Foundation
import Synchronization
import Testing
@testable import DiskEngine

/// A pretend Mac inside a temporary folder: two application folders and two libraries.
final class AppFixture: @unchecked Sendable {
    let fx: Fixture
    private let groups = Mutex<[String: [String]]>([:])
    let trashLog = TrashLog()
    let finderCalls = TrashLog()
    /// How many times Finder was asked to move to the Trash.
    let finderBatches = Mutex(0)
    private let trashed = Mutex(0)

    init() throws {
        fx = try Fixture()
        for folder in ["Applications", "Home/Applications", "Home/Library", "Library", "Trash"] {
            try fx.folder(folder)
        }
    }

    var roots: AppRoots {
        AppRoots(applicationFolders: [fx.path("Applications"), fx.path("Home/Applications")],
                 userLibrary: fx.path("Home/Library"), systemLibrary: fx.path("Library"))
    }

    var metadata: AppMetadata {
        AppMetadata(entitledGroups: { [self] path in groups.withLock { $0[path] ?? [] } },
                    lastUsed: { _ in nil })
    }

    func plist(_ relative: String, _ value: [String: Any]) throws {
        try fx.file(relative, size: 0)
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: fx.path(relative)))
    }

    @discardableResult
    func app(_ name: String, _ id: String, in folder: String = "Applications", version: String = "1.0",
             embedded: [String: String] = [:], groups entitled: [String] = []) throws -> String {
        let bundle = "\(folder)/\(name).app"
        try plist(bundle + "/Contents/Info.plist",
                  ["CFBundleIdentifier": id, "CFBundleShortVersionString": version])
        try fx.file(bundle + "/Contents/MacOS/\(name)", size: 5000)
        for (relative, inner) in embedded {
            try plist("\(bundle)/Contents/\(relative)/Contents/Info.plist", ["CFBundleIdentifier": inner])
        }
        groups.withLock { $0[fx.path(bundle)] = entitled }
        return fx.path(bundle)
    }

    /// A related folder holding one file, below the user or the system library.
    @discardableResult
    func data(_ relative: String, system: Bool = false) throws -> String {
        let full = (system ? "Library/" : "Home/Library/") + relative
        try fx.file(full + "/blob", size: 3000)
        return fx.path(full)
    }

    @discardableResult
    func entry(_ relative: String) throws -> String {
        try fx.file("Home/Library/" + relative, size: 100)
    }

    func installed() async throws -> [InstalledApp] {
        try await AppDiscovery(roots: roots, metadata: metadata).installedApps().apps
    }

    func related(_ ids: [String], protected: ProtectedPaths = .none) async throws -> RelatedScan {
        let all = try await installed()
        let chosen = all.filter { ids.contains($0.bundleIdentifier ?? "") }
        return try await RelatedFileFinder(roots: roots, protected: protected)
            .relatedItems(for: chosen, installed: all)
    }

    /// Moves into the fixture's own Trash. `refusing` makes matching paths fail.
    func uninstaller(protected: ProtectedPaths = .none, refusing: String? = nil,
                     mover: PrivilegedMover = .cancelling) -> Uninstaller {
        let cleaner = Cleaner(trash: { [self] url in
            if let refusing, url.path.hasSuffix(refusing) { throw CocoaError(.fileWriteNoPermission) }
            try #require(url.path.hasPrefix(fx.root + "/"))
            let number = trashed.withLock { $0 += 1; return $0 }
            let target = URL(fileURLWithPath: fx.path("Trash/\(number)-\(url.lastPathComponent)"))
            try FileManager.default.moveItem(at: url, to: target)
            trashLog.record(url)
            return target
        })
        return Uninstaller(cleaner: cleaner, roots: roots, protected: protected, mover: mover,
                           trash: fx.path("Trash"))
    }

    /// Stands in for Finder after the password: it moves what this user cannot, inside the fixture
    /// only. `leaving` stay where they are, `naming` is the name one gets in the Trash, and `failing`
    /// is thrown at the end, as a reply would be.
    func finder(leaving: Set<String> = [], naming: @escaping @Sendable (String) -> String = { $0 },
                failing: FinderError? = nil) -> PrivilegedMover {
        PrivilegedMover(
            trash: { [self] urls in
                finderBatches.withLock { $0 += 1 }
                for url in urls {
                    finderCalls.record(url)
                    guard !leaving.contains(url.lastPathComponent) else { continue }
                    try forced(url.path, to: fx.path("Trash/" + naming(url.lastPathComponent)))
                }
                if let failing { throw failing }
            },
            move: { [self] url, folder in
                finderCalls.record(url)
                if let failing { throw failing }
                try forced(url.path, to: folder.path + "/" + url.lastPathComponent)
            })
    }

    private func forced(_ path: String, to target: String) throws {
        try #require(path.hasPrefix(fx.root + "/") && target.hasPrefix(fx.root + "/"))
        // A folder has to be writable to get another parent, so it is opened too.
        let parents = [path, target].map { ($0 as NSString).deletingLastPathComponent }
        let folders = Set(parents + [path])
        let modes = folders.map { folder -> (String, mode_t) in
            var info = stat()
            lstat(folder, &info)
            chmod(folder, 0o755)
            return (folder, info.st_mode & 0o7777)
        }
        defer {
            for (folder, mode) in modes { chmod(folder == path ? target : folder, mode) }
        }
        try #require(renamex_np(path, target, UInt32(RENAME_EXCL)) == 0)
    }

    func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
}

extension PrivilegedMover {
    /// Finder with a password prompt that is declined. Nothing moves.
    static var cancelling: PrivilegedMover {
        PrivilegedMover(trash: { _ in throw FinderError.cancelled }, move: { _, _ in throw FinderError.cancelled })
    }
}

extension RelatedScan {
    func item(_ path: String) -> RelatedItem? { items.first { $0.path == path } }
}

extension RelatedItem {
    /// The same item claiming to be somewhere else.
    func moved(to other: String) -> RelatedItem {
        RelatedItem(path: other, bytes: bytes, kind: kind, confidence: confidence, reason: reason,
                    needsAdministrator: needsAdministrator, owners: owners, identity: identity)
    }
}
