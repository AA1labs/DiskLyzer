import Foundation

public enum DuplicateRefusal: Error, LocalizedError, Equatable {
    case noCopyLeft, notInGroup, chosenChanged, noVerifiedCopy

    public var errorDescription: String? {
        switch self {
        case .noCopyLeft: "Keep at least one copy."
        case .notInGroup: "The selection does not belong to these duplicates."
        case .chosenChanged: "A selected file changed since the search. Search again."
        case .noVerifiedCopy: "No copy that you keep is still identical. Search again."
        }
    }
}

extension DuplicateGroup {
    /// Refuses a selection that would leave no copy.
    public func checkSelection(_ chosen: Set<NodeID>) throws(DuplicateRefusal) {
        let ids = Set(files.map(\.id))
        guard chosen.isSubset(of: ids) else { throw .notInGroup }
        guard chosen.count < ids.count else { throw .noCopyLeft }
    }

    /// Reads the files again, immediately before removal: each chosen one must still hold these
    /// contents, and so must at least one that stays.
    public func verifyRemoval(of chosen: Set<NodeID>) async throws {
        try checkSelection(chosen)
        let task = Task.detached(priority: .utility) { try FileHasher.withoutDownloads { try verify(chosen) } }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func verify(_ chosen: Set<NodeID>) throws {
        let hasher = FileHasher()
        func matches(_ file: DuplicateFile) throws -> Bool {
            do {
                return try hasher.digest(file.path, file.probe, whole: true) == digest
            } catch is ProbeFailure {
                return false
            }
        }
        for file in files where chosen.contains(file.id) {
            guard try matches(file) else { throw DuplicateRefusal.chosenChanged }
        }
        for file in files where !chosen.contains(file.id) {
            if try matches(file) { return }
        }
        throw DuplicateRefusal.noVerifiedCopy
    }
}
