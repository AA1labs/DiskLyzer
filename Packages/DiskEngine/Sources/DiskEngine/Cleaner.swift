import Foundation
import CRemoveTree

public enum RemovalMethod: Sendable { case trash, permanent }

public struct RemovalResult: Sendable {
    public let item: CollectedItem
    public let error: String?
    /// A permanent delete stopped partway.
    public let isPartial: Bool
}

struct RemovalFailure: Error {
    let message: String
    var isPartial = false
}

public struct Cleaner: Sendable {
    private let trash: @Sendable (URL) throws -> Void

    public init(trash: @escaping @Sendable (URL) throws -> Void = Cleaner.systemTrash) {
        self.trash = trash
    }

    public static func systemTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Removes the items one by one. Each is checked again immediately before it goes.
    public func remove(_ items: [CollectedItem], method: RemovalMethod) async -> [RemovalResult] {
        await Task.detached { items.map { remove($0, method: method) } }.value
    }

    private func remove(_ item: CollectedItem, method: RemovalMethod) -> RemovalResult {
        do {
            try verify(item.path, is: item.identity)
            switch method {
            case .trash:
                try ContentsCheck.safety(of: item.path, identity: item.identity)
                try trash(URL(fileURLWithPath: item.path))
            case .permanent: try delete(item)
            }
            return RemovalResult(item: item, error: nil, isPartial: false)
        } catch let failure as RemovalFailure {
            return RemovalResult(item: item, error: failure.message, isPartial: failure.isPartial)
        } catch {
            return RemovalResult(item: item, error: error.localizedDescription, isPartial: false)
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
        let parent = (item.path as NSString).deletingLastPathComponent
        let staged = (parent as NSString).appendingPathComponent(".disklyzer-delete-\(UUID().uuidString)")
        guard renamex_np(item.path, staged, UInt32(RENAME_EXCL)) == 0 else {
            throw RemovalFailure(message: "Cannot delete it: \(reason())")
        }
        do {
            try verifyObject(staged, is: item.identity)
            // Nothing new can arrive through the old path now.
            try ContentsCheck.unchanged(item, at: staged)
        } catch let failure as RemovalFailure {
            throw RemovalFailure(message: failure.message + restore(staged, to: item.path))
        }
        var removedSome: Int32 = 0
        let code = dl_remove_tree(staged, &removedSome)
        guard code != 0 else { return }
        let message = "Cannot delete it: \(String(cString: strerror(code)))"
        throw RemovalFailure(message: message + restore(staged, to: item.path), isPartial: removedSome != 0)
    }

    /// Gives a staged item its name back. Returns what to add to the error if that fails.
    private func restore(_ staged: String, to path: String) -> String {
        if renamex_np(staged, path, UInt32(RENAME_EXCL)) == 0 { return "" }
        return " It could not be renamed back and is now at \(staged)."
    }

    private func reason() -> String { String(cString: strerror(errno)) }
}
