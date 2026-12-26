import Foundation

/// The names in a folder, or why there are none.
enum FolderListing: Equatable {
    case names([String])
    case missing
    /// Its own permissions do not allow opening it.
    case closed
    /// Anything else, such as macOS privacy protection.
    case unreadable

    init(_ folder: String) {
        var info = stat()
        guard lstat(folder, &info) == 0 else {
            self = Self.failure(errno)
            return
        }
        // A link could lead anywhere.
        guard info.st_mode & S_IFMT == S_IFDIR else {
            self = .unreadable
            return
        }
        guard let handle = opendir(folder) else {
            self = Self.failure(errno)
            return
        }
        closedir(handle)
        // Without execute permission the names can be listed, but nothing in the folder can be looked at.
        guard lstat(folder + "/.", &info) == 0 else {
            self = Self.failure(errno)
            return
        }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
            self = .unreadable
            return
        }
        self = .names(names)
    }

    /// Permissions give EACCES. Privacy protection gives EPERM.
    static func failure(_ code: Int32) -> FolderListing {
        switch code {
        case ENOENT: .missing
        case EACCES: .closed
        default: .unreadable
        }
    }
}
