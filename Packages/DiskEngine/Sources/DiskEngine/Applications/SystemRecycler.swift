import AppKit

/// Moves one item to the Trash the way Finder does and returns where it went. macOS asks for an
/// administrator password itself when the move needs one.
public typealias SystemRecycler = @Sendable (URL) async throws -> URL?

public let workspaceRecycler: SystemRecycler = { url in try await recycle(url) }

@MainActor private func recycle(_ url: URL) async throws -> URL? {
    try await withCheckedThrowingContinuation { continuation in
        NSWorkspace.shared.recycle([url]) { moved, error in
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: moved.values.first)
            }
        }
    }
}
