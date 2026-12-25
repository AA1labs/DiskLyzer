import Foundation

/// The contents are in the cloud. Reading would download them.
private let datalessFlag: UInt32 = 0x4000_0000

enum ProbeFailure: Error { case changed, unreadable, cloudOnly }

/// What the file system says about a file without reading it.
struct FileProbe: Sendable {
    let identity: FileIdentity
    let size: UInt64
    let modified: Stamp
    let links: UInt16
    var allocated: UInt64 = 0
    var cloneID: UInt64 = 0
    var clones: UInt32 = 0

    static func mayRead(flags: UInt32) -> Bool { flags & datalessFlag == 0 }

    private init(_ info: stat) throws(ProbeFailure) {
        guard info.st_mode & S_IFMT == S_IFREG else { throw .changed }
        guard Self.mayRead(flags: info.st_flags) else { throw .cloudOnly }
        identity = FileIdentity(device: info.st_dev, inode: info.st_ino)
        size = UInt64(max(info.st_size, 0))
        modified = Stamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
        links = info.st_nlink
    }

    /// Looks at a path without following a link at its end.
    init(path: String) throws(ProbeFailure) {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw errno == ENOENT ? .changed : .unreadable }
        try self.init(info)
        readStorage(path)
    }

    /// The same file with the same contents, as far as the file system tells.
    func isSameFile(as other: FileProbe) -> Bool {
        identity == other.identity && size == other.size && modified == other.modified
    }

    /// Opens for reading only if it is still this file and no part of the path is a link.
    func open(_ path: String) throws(ProbeFailure) -> Int32 {
        // Checked right before opening, as the file may have been moved to the cloud.
        guard try FileProbe(path: path).isSameFile(as: self) else { throw .changed }
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw .unreadable }
        do {
            try confirm(fd)
        } catch {
            close(fd)
            throw error
        }
        _ = fcntl(fd, F_NOCACHE, 1)
        return fd
    }

    func confirm(_ fd: Int32) throws(ProbeFailure) {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw .unreadable }
        guard try FileProbe(info).isSameFile(as: self) else { throw .changed }
    }

    /// Allocated size and clone family, the attributes that the scan reads.
    private mutating func readStorage(_ path: String) {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)
        want.forkattr = 0x1100  // Clone ID and number of clones.
        var reply = [UInt8](repeating: 0, count: 24)
        let options = UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)
        let status = reply.withUnsafeMutableBytes {
            getattrlist(path, &want, $0.baseAddress!, $0.count, options)
        }
        guard status == 0 else { return }
        reply.withUnsafeBytes {
            allocated = $0.loadUnaligned(fromByteOffset: 4, as: UInt64.self)
            cloneID = $0.loadUnaligned(fromByteOffset: 12, as: UInt64.self)
            clones = $0.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
        }
    }
}
