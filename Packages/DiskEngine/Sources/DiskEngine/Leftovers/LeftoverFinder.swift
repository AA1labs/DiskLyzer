import Foundation

/// Files in the user's library that are named after apps which are no longer found anywhere.
public struct LeftoverFinder: Sweeper {
    private let sources: LeftoverSources
    private let remover: FoundRemover

    private struct Candidate {
        let path: String
        let kind: RelatedKind
        let identifier: String
        let team: String?
    }

    public init(sources: LeftoverSources = .system, cleaner: Cleaner = Cleaner()) {
        self.sources = sources
        remover = FoundRemover(cleaner: cleaner, protected: nil)
    }

    init(sources: LeftoverSources, cleaner: Cleaner, protected: ProtectedPaths) {
        self.sources = sources
        remover = FoundRemover(cleaner: cleaner, protected: protected)
    }

    public func find() -> AsyncStream<SweepEvent> {
        events { await search($0) }
    }

    public func restore(_ report: UninstallReport) async -> [SkippedRemoval] {
        await remover.restore(report)
    }

    /// Looks for the apps again first, so that one installed meanwhile keeps its files.
    public func remove(_ items: [FoundItem]) async -> UninstallReport {
        let evidence: InstalledEvidence
        do {
            evidence = try await InstalledEvidence.gather(sources)
        } catch {
            let skipped = items.map { SkippedRemoval(path: $0.path, reason: "Cancelled.") }
            return UninstallReport(results: [], skipped: skipped)
        }
        let folders = Set(userLocations.map(\.path))
        return await remover.remove(items) { item in
            let parent = (item.path as NSString).deletingLastPathComponent
            guard folders.contains(parent), let identifier = item.identifier else { return "This is protected." }
            let now = evidence.judge(identifier, team: team(of: item.path), sources: sources)
            if now == .owned { return "Its app is installed or running now." }
            if item.shared == nil, case .shared(let why) = now { return why + " Check again." }
            return nil
        }
    }

    private var userLocations: [Location] { sources.roots.locations.filter { !$0.isSystem } }

    private func team(of path: String) -> String? {
        guard case .identifier(_, let team) = LeftoverName.parse((path as NSString).lastPathComponent)
        else { return nil }
        return team
    }

    private func search(_ output: AsyncStream<SweepEvent>.Continuation) async {
        output.yield(.progress(SweepProgress(done: 0, total: 0, current: nil)))
        let evidence: InstalledEvidence
        do {
            evidence = try await InstalledEvidence.gather(sources)
        } catch {
            return
        }
        evidence.notes.forEach { output.yield(.note($0)) }
        let candidates = list(to: output)
        let groups = groupKeys(candidates)
        for (index, candidate) in candidates.enumerated() {
            if Task.isCancelled { return }
            output.yield(.progress(SweepProgress(done: index, total: candidates.count, current: candidate.path)))
            judge(candidate, group: groups[candidate.identifier] ?? candidate.identifier, evidence, output)
        }
        output.yield(.progress(SweepProgress(done: candidates.count, total: candidates.count, current: nil)))
    }

    private func judge(_ candidate: Candidate, group: String, _ evidence: InstalledEvidence,
                       _ output: AsyncStream<SweepEvent>.Continuation) {
        let shared: String?
        switch evidence.judge(candidate.identifier, team: candidate.team, sources: sources) {
        case .owned: return
        case .shared(let why): shared = why
        case .free: shared = nil
        }
        var info = stat()
        guard lstat(candidate.path, &info) == 0, FileProbe.mayRead(flags: info.st_flags) else { return }
        do {
            let size = try ItemSizer().size(of: candidate.path)
            if size.denied {
                output.yield(.note("Parts of \((candidate.path as NSString).lastPathComponent) could not be read."))
            }
            output.yield(.found(FoundItem(
                path: candidate.path, kind: .related(candidate.kind), bytes: size.bytes, files: size.files,
                modified: size.modified, created: nil, identity: identity(of: info),
                identifier: candidate.identifier, group: group, name: name(of: group), shared: shared,
                installedName: nil)))
        } catch {
            // Sizing throws only when cancelled.
        }
    }

    /// The direct children of the user's library folders that carry an identifier.
    private func list(to output: AsyncStream<SweepEvent>.Continuation) -> [Candidate] {
        let rules = remover.protected ?? .system
        let locations = userLocations
        let folders = Set(locations.map(\.path))
        var found: [Candidate] = []
        var plain: Set<String> = []
        for location in locations {
            for name in names(in: location.path, output) where !name.hasPrefix(".") {
                let path = location.path + "/" + name
                var info = stat()
                if folders.contains(path) || lstat(path, &info) != 0 { continue }
                if info.st_mode & S_IFMT == S_IFLNK || rules.covers(path) { continue }
                switch LeftoverName.parse(name) {
                case .excluded: continue
                case .plain: plain.insert(name.lowercased())
                case .identifier(let id, let team):
                    found.append(Candidate(path: path, kind: location.kind, identifier: id, team: team))
                }
            }
        }
        output.yield(.plainNames(plain.count))
        return found
    }

    private func names(in folder: String, _ output: AsyncStream<SweepEvent>.Continuation) -> [String] {
        var info = stat()
        if lstat(folder, &info) != 0 && errno == ENOENT { return [] }
        // A library folder that is a link could lead anywhere.
        guard info.st_mode & S_IFMT == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            output.yield(.unreadable((folder as NSString).lastPathComponent))
            return []
        }
        return names.sorted()
    }

    /// Each identifier goes under the shortest other one that it extends.
    private func groupKeys(_ candidates: [Candidate]) -> [String: String] {
        let all = Set(candidates.map(\.identifier)).sorted { ($0.count, $0) < ($1.count, $1) }
        return Dictionary(uniqueKeysWithValues: all.map { id in
            (id, all.first { id.lowercased().hasPrefix($0.lowercased() + ".") } ?? id)
        })
    }

    /// From the container's own metadata if it says, or else from the identifier.
    private func name(of identifier: String) -> String {
        let file = sources.roots.userLibrary + "/Containers/" + identifier
            + "/.com.apple.containermanagerd.metadata.plist"
        let info = readPlist(file)?["MCMMetadataInfo"] as? [String: Any]
        if let name = info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String { return name }
        let parts = identifier.split(separator: ".").map(String.init)
        let vague: Set<String> = ["app", "mac", "macos", "helper", "client", "desktop", "osx"]
        let last = parts.last { !vague.contains($0.lowercased()) } ?? identifier
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}
