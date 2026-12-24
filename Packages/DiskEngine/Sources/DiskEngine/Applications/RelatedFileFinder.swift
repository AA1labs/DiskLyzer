import Foundation

public struct RelatedFileFinder: Sendable {
    private let roots: AppRoots
    private let protected: ProtectedPaths
    private let measure: @Sendable (String) -> Bool

    /// `measure` says whether to size an item. Looking inside another app's container can
    /// make macOS ask for permission.
    public init(roots: AppRoots = .standard, measure: @escaping @Sendable (String) -> Bool = { _ in true }) {
        self.init(roots: roots, protected: .system, measure: measure)
    }

    init(roots: AppRoots, protected: ProtectedPaths,
         measure: @escaping @Sendable (String) -> Bool = { _ in true }) {
        self.roots = roots
        self.protected = protected
        self.measure = measure
    }

    /// The files of the selected apps, each listed once. `installed` is every app found, so that
    /// shared items are recognised. Items are only ever direct children of the library folders.
    public func relatedItems(for selected: [InstalledApp],
                             installed: [InstalledApp]) async throws -> RelatedScan {
        try await index(installed: installed).items(for: selected)
    }

    /// Looks through the library folders once, for any selection made afterwards.
    public func index(installed: [InstalledApp]) async throws -> RelatedIndex {
        let signatures = installed.map(AppSignature.init)
        var entries: [RelatedIndex.Entry] = []
        var unreadable: [String] = []
        for location in roots.locations {
            for name in names(in: location, unreadable: &unreadable) {
                try Task.checkCancellation()
                let path = location.path + "/" + name
                let candidate = Candidate(name: name, location: location, program: program(path, location.kind))
                let claims = claims(on: candidate, signatures)
                if !claims.isEmpty {
                    entries.append(RelatedIndex.Entry(path: path, location: location, claims: claims))
                }
            }
        }
        return RelatedIndex(entries: entries, unreadable: unreadable, protected: protected, measure: measure)
    }

    private func claims(on candidate: Candidate, _ signatures: [AppSignature]) -> [RelatedIndex.Claim] {
        let claims = signatures.compactMap { signature in
            signature.claim(on: candidate).map { RelatedIndex.Claim(app: signature.app, claim: $0) }
        }
        // An app with the exact identifier outranks one whose identifier is merely shorter.
        guard claims.contains(where: { $0.claim.strength == .exact }) else { return claims }
        return claims.filter { $0.claim.strength != .prefix }
    }

    private func names(in location: Location, unreadable: inout [String]) -> [String] {
        var info = stat()
        guard lstat(location.path, &info) == 0 else {
            if errno != ENOENT { unreadable.append(location.path) }
            return []
        }
        // A library folder that is a link could lead anywhere.
        guard info.st_mode & S_IFMT == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: location.path) else {
            unreadable.append(location.path)
            return []
        }
        return names.sorted()
    }

    private func program(_ path: String, _ kind: RelatedKind) -> String? {
        guard kind == .launchAgent || kind == .launchDaemon, let plist = readPlist(path) else { return nil }
        return plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
    }
}
