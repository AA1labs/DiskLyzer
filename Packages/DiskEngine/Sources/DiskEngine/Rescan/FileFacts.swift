import Foundation

/// A folder as it is now. Nil if it is not a folder that is stored here.
struct FolderFacts {
    let device: Int32
    let inode: UInt64
    let modified: UInt32
    let changedAt: Int64

    init?(path: [UInt8]) {
        var info = stat()
        let found = (path + [0]).withUnsafeBytes {
            lstat($0.baseAddress!.assumingMemoryBound(to: CChar.self), &info)
        }
        // A cloud-only folder is left out by the scan.
        guard found == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_flags & 0x4000_0000 == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        modified = UInt32(clamping: info.st_mtimespec.tv_sec)
        changedAt = nanoseconds(info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec)
    }
}

/// A file as it is now, with the same attributes that the scan reads.
struct FileFacts {
    private let modified: UInt32
    private let inode: UInt64
    private let links: UInt32
    private let bytes: UInt64

    init?(path: [UInt8]) {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.commonattr = attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FILEID)
        want.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        // Length, time (two words), inode, link count and size.
        var reply = (UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
        let status = (path + [0]).withUnsafeBytes { name in
            withUnsafeMutableBytes(of: &reply) {
                getattrlist(name.baseAddress!.assumingMemoryBound(to: CChar.self), &want, $0.baseAddress!, $0.count,
                            UInt32(FSOPT_NOFOLLOW))
            }
        }
        guard status == 0 else { return nil }
        let values = withUnsafeBytes(of: &reply) { raw in
            (raw.loadUnaligned(fromByteOffset: 4, as: Int64.self), raw.loadUnaligned(fromByteOffset: 20, as: UInt64.self),
             raw.loadUnaligned(fromByteOffset: 28, as: UInt32.self), raw.loadUnaligned(fromByteOffset: 32, as: Int64.self))
        }
        modified = UInt32(clamping: values.0)
        inode = values.1
        links = values.2
        bytes = UInt64(max(values.3, 0))
    }

    func agrees(with kid: Kid) -> Bool {
        modified == kid.modified && inode == kid.inode && links == kid.links && bytes == kid.bytes
    }
}

/// For telling two times apart, not for reading them.
func nanoseconds(_ seconds: Int, _ nanoseconds: Int) -> Int64 {
    Int64(seconds) &* 1_000_000_000 &+ Int64(nanoseconds)
}
