import Foundation

/// The folders inside the cache folders of sandboxed apps. Each container is named after its app.
extension QuickClean {
    private static let containers = "Library/Containers"

    /// Only listing, as there can be hundreds: what is empty is not sized.
    func containerCandidates(to continuation: AsyncStream<QuickCleanEvent>.Continuation) -> [CacheCandidate] {
        guard includesContainers else { return [] }
        var found: [CacheCandidate] = []
        for id in folders(in: Self.containers, to: continuation) where !Task.isCancelled {
            // A container named by a number cannot be matched to a running app.
            guard !id.hasPrefix("."), !Self.isApple(id), !id.lowercased().contains("disklyzer"),
                  UUID(uuidString: id) == nil else { continue }
            let caches = "\(Self.containers)/\(id)/Data/Library/Caches"
            guard isReal(caches) else { continue }
            let owner = containerOwner(id)
            for child in folders(in: caches, to: continuation) where !child.hasPrefix(".") {
                let relative = caches + "/" + child
                if child.lowercased().contains("disklyzer") || !isReal(relative) || isEmpty(relative) { continue }
                found.append(CacheCandidate(relative: relative, kind: .appCache, owner: owner))
            }
        }
        return found
    }

    /// Only a real folder is listed. What is not one is left for the sizing to report.
    private func isEmpty(_ relative: String) -> Bool {
        guard case .folder = reach(relative) else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: home + "/" + relative))?.isEmpty == true
    }

    private func containerOwner(_ id: String) -> CacheOwner {
        var owner = CacheOwner(ids: [id], group: id.lowercased(), groupName: id, isIdentified: true)
        if let app = installedApp(withID: id) {
            owner.names = [app.name]
            (owner.appName, owner.appPath) = (app.name, app.path)
            (owner.group, owner.groupName) = (app.path, app.name)
        }
        return owner
    }
}
