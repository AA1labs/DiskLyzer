import DiskEngine
import Foundation

/// The file that holds the last finished scan, readable by this user only.
struct ScanStore: Sendable {
    /// Far more than a full disk needs.
    private static let sizeLimit = 2_000_000_000
    private static let temporaryPrefix = ".last-scan-"

    let folder: URL
    var file: URL { folder.appendingPathComponent("last-scan.dlz") }

    /// `~/Library/Application Support/<bundle identifier>`.
    static var standard: ScanStore? {
        guard let identifier = Bundle.main.bundleIdentifier,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return ScanStore(folder: support.appendingPathComponent(identifier, isDirectory: true))
    }

    var exists: Bool {
        var info = stat()
        return lstat(file.path, &info) == 0
    }

    /// Nil if there is none, it is not a valid scan or the scanned folder is gone.
    func read() -> RememberedScan? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= Self.sizeLimit else { return nil }
        do {
            guard let data = try handle.readToEnd() else { return nil }
            let scan = try RememberedScan(data: data)
            return scan.rootIsUnchanged ? scan : nil
        } catch {
            NSLog("The saved scan was not read: %@", String(describing: error))
            return nil
        }
    }

    /// Written beside the file and then renamed over it, which replaces a link rather than follow it.
    func write(_ data: Data) throws {
        try prepareFolder()
        removeTemporaries()
        var temporary = folder.appendingPathComponent(Self.temporaryPrefix + UUID().uuidString)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw failure() }
        defer { unlink(temporary.path) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        try exclude(&temporary)
        guard rename(temporary.path, file.path) == 0 else { throw failure() }
    }

    func delete() {
        if unlink(file.path) != 0 && errno != ENOENT {
            NSLog("The saved scan was not deleted: %@", failure().localizedDescription)
        }
        removeTemporaries()
    }

    private func prepareFolder() throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, chmod(folder.path, 0o700) == 0
        else { throw CocoaError(.fileWriteNoPermission) }
        var url = folder
        try exclude(&url)
    }

    private func exclude(_ url: inout URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Left behind if the app ended while writing.
    private func removeTemporaries() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(Self.temporaryPrefix) {
            unlink(folder.appendingPathComponent(name).path)
        }
    }

    private func failure() -> Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
