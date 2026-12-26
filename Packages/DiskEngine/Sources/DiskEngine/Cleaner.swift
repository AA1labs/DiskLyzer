import Foundation
import CRemoveTree

public enum RemovalMethod: Sendable { case trash, permanent }

public struct RemovalResult: Sendable {
    public let item: CollectedItem
    public let error: String?
    /// A permanent delete stopped partway.
    public let isPartial: Bool
    /// Where the Trash put it, if it went there and the system said where.
    public var trashed: URL?
}

/// Why an item could not be taken back out of the Trash. Nothing has moved.
public enum RestoreError: Error, LocalizedError, Equatable {
    case emptied, replaced, nameTaken, parentMissing, parentIsLink, noPermission
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .emptied: "It is no longer in the Trash, which may have been emptied."
        case .replaced: "What is in the Trash now is not the item that was moved there."
        case .nameTaken: "Something else now has its name, so it stays in the Trash."
        case .parentMissing: "The folder it was in is missing."
        case .parentIsLink: "A folder above it is now a link."
        case .noPermission:
            "No permission to move it back. Allow DiskLyzer in Full Disk Access, or use Put Back in Finder."
        case .failed(let message): "Cannot move it back: \(message)"
        }
    }
}

struct RemovalFailure: LocalizedError {
    let message: String
    var isPartial = false
    /// The system error behind it, or zero.
    var code: Int32 = 0
    var errorDescription: String? { message }
}

public struct Cleaner: Sendable {
    private let trash: @Sendable (URL) throws -> URL?

    /// `trash` returns where the item now is.
    public init(trash: @escaping @Sendable (URL) throws -> URL? = Cleaner.systemTrash) {
        self.trash = trash
    }

    public static func systemTrash(_ url: URL) throws -> URL? {
        var moved: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &moved)
        return moved as URL?
    }

    /// Removes the items one by one. Each is checked again immediately before it goes.
    public func remove(_ items: [CollectedItem], method: RemovalMethod) async -> [RemovalResult] {
        await Task.detached { items.map { remove($0, method: method) } }.value
    }

    private func remove(_ item: CollectedItem, method: RemovalMethod) -> RemovalResult {
        do {
            try verify(item.path, is: item.identity)
            var result = RemovalResult(item: item, error: nil, isPartial: false)
            switch method {
            case .trash:
                try checkBeforeTrash(item)
                result.trashed = try trash(URL(fileURLWithPath: item.path))
            case .permanent: try delete(item)
            }
            return result
        } catch let failure as RemovalFailure {
            return RemovalResult(item: item, error: failure.message, isPartial: failure.isPartial)
        } catch {
            return RemovalResult(item: item, error: error.localizedDescription, isPartial: false)
        }
    }

    /// An item from a remembered scan must also still hold what the scan saw.
    private func checkBeforeTrash(_ item: CollectedItem) throws {
        if item.isRemembered {
            try ContentsCheck.unchanged(item, at: item.path)
        } else {
            try ContentsCheck.safety(of: item.path, identity: item.identity)
        }
    }

    /// What is checked before a move to the Trash, for a move that the system carries out.
    func check(_ path: String, is identity: FileIdentity) throws {
        try verify(path, is: identity)
        try ContentsCheck.safety(of: path, identity: identity)
    }

    /// Moves a trashed item back to where it was, never over anything else.
    public func restore(_ item: CollectedItem, from trashed: URL) async throws {
        try await Task.detached { try putBack(item, from: trashed.path) }.value
    }

    private func putBack(_ item: CollectedItem, from trashed: String) throws {
        try checkPutBack(item, from: trashed)
        // Exclusive, so a name taken since the check above is still never overwritten.
        guard renamex_np(trashed, item.path, UInt32(RENAME_EXCL)) == 0 else {
            throw restoreError(errno, missing: .emptied)
        }
    }

    /// What must hold before anything goes back: it is the same item, the folders above are real
    /// and the name is free.
    func checkPutBack(_ item: CollectedItem, from trashed: String) throws {
        var info = stat()
        guard lstat(trashed, &info) == 0 else { throw restoreError(errno, missing: .emptied) }
        guard info.st_mode & S_IFMT != S_IFLNK,
              FileIdentity(device: info.st_dev, inode: info.st_ino) == item.identity
        else { throw RestoreError.replaced }
        try checkParents(of: item.path)
        guard lstat(item.path, &info) != 0 else { throw RestoreError.nameTaken }
        guard errno == ENOENT else { throw restoreError(errno, missing: .parentMissing) }
    }

    /// Every folder above the original place must still be a real folder.
    private func checkParents(of path: String) throws {
        var parent = ""
        for part in path.utf8.split(separator: UInt8(ascii: "/")).dropLast() {
            parent += "/" + String(decoding: part, as: UTF8.self)
            var info = stat()
            guard lstat(parent, &info) == 0 else { throw restoreError(errno, missing: .parentMissing) }
            if info.st_mode & S_IFMT == S_IFLNK { throw RestoreError.parentIsLink }
            if info.st_mode & S_IFMT != S_IFDIR { throw RestoreError.parentMissing }
        }
    }

    private func restoreError(_ code: Int32, missing: RestoreError) -> RestoreError {
        switch code {
        case ENOENT: missing
        case EPERM, EACCES: .noPermission
        case EEXIST, ENOTEMPTY: .nameTaken
        default: .failed(String(cString: strerror(code)))
        }
    }

    /// The path must lead through real folders only, to the same object the scan saw.
    private func verify(_ path: String, is identity: FileIdentity) throws {
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            .dropFirst().map { String(decoding: $0, as: UTF8.self) }
        guard path.hasPrefix("/"), !parts.isEmpty,
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { throw RemovalFailure(message: "Not a full path to an item.") }
        var parent = ""
        for part in parts.dropLast() {
            parent += "/" + part
            guard try status(parent).st_mode & S_IFMT == S_IFDIR else {
                throw RemovalFailure(message: "A folder above it is now a link. Scan again.")
            }
        }
        try verifyObject(path, is: identity)
    }

    private func verifyObject(_ path: String, is identity: FileIdentity) throws {
        let info = try status(path)
        guard info.st_mode & S_IFMT != S_IFLNK,
              FileIdentity(device: info.st_dev, inode: info.st_ino) == identity
        else { throw RemovalFailure(message: "It changed since the scan. Scan again.") }
    }

    private func status(_ path: String) throws -> stat {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw RemovalFailure(message: "Cannot check it: \(reason())")
        }
        return info
    }

    /// Takes the item out of reach under a hidden name, checks that it is still the right one,
    /// then deletes it. Neither links nor other mounted volumes are entered.
    private func delete(_ item: CollectedItem) throws {
        // Nothing new can arrive through the old path once it is staged.
        try stageAndRemove(item.path, identity: item.identity) { try ContentsCheck.unchanged(item, at: $0) }
    }

    /// Deletes something the user has already put in the Trash and confirmed. Unlike `remove`, what
    /// it holds is not looked through: a repository there was thrown away on purpose. Only for
    /// emptying the Trash.
    func discard(_ path: String, identity: FileIdentity) throws {
        try verify(path, is: identity)
        try stageAndRemove(path, identity: identity) { _ in }
    }

    private func stageAndRemove(_ path: String, identity: FileIdentity,
                                check: (String) throws -> Void) throws {
        let parent = (path as NSString).deletingLastPathComponent
        let staged = (parent as NSString).appendingPathComponent(".disklyzer-delete-\(UUID().uuidString)")
        guard renamex_np(path, staged, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            throw RemovalFailure(message: "Cannot delete it: \(String(cString: strerror(code)))", code: code)
        }
        do {
            try verifyObject(staged, is: identity)
            try check(staged)
        } catch let failure as RemovalFailure {
            throw RemovalFailure(message: failure.message + restore(staged, to: path))
        }
        var removedSome: Int32 = 0
        let code = dl_remove_tree(staged, &removedSome)
        guard code != 0 else { return }
        let message = "Cannot delete it: \(String(cString: strerror(code)))"
        throw RemovalFailure(message: message + restore(staged, to: path), isPartial: removedSome != 0,
                             code: code)
    }

    /// Gives a staged item its name back. Returns what to add to the error if that fails.
    private func restore(_ staged: String, to path: String) -> String {
        if renamex_np(staged, path, UInt32(RENAME_EXCL)) == 0 { return "" }
        return " It could not be renamed back and is now at \(staged)."
    }

    private func reason() -> String { String(cString: strerror(errno)) }
}
