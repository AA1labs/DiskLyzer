import CryptoKit
import Foundation

/// Reads files in chunks, uncached. One per reader.
final class FileHasher {
    private static let chunk = 1 << 20
    private static let edge = 64 * 1024
    private let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16384)
    var willOpen: (@Sendable (String) -> Void)?
    private(set) var bytesRead: UInt64 = 0

    deinit { buffer.deallocate() }

    /// Runs `body` with a guarantee that reading cannot download a cloud file: it fails instead.
    static func withoutDownloads<T>(_ body: () throws -> T) rethrows -> T {
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let before = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { if before >= 0 { setiopolicy_np(type, IOPOL_SCOPE_THREAD, before) } }
        return try body()
    }

    /// A hash of the first and last blocks, or of everything.
    func digest(_ path: String, _ probe: FileProbe, whole: Bool) throws -> Data {
        willOpen?(path)
        let fd = try probe.open(path)
        defer { close(fd) }
        var hash = SHA256()
        let edge = UInt64(Self.edge)
        if whole || probe.size <= 2 * edge {
            try read(fd, from: 0, count: probe.size, into: &hash)
        } else {
            try read(fd, from: 0, count: edge, into: &hash)
            try read(fd, from: probe.size - edge, count: edge, into: &hash)
        }
        try probe.confirm(fd)
        return Data(hash.finalize())
    }

    private func read(_ fd: Int32, from start: UInt64, count: UInt64, into hash: inout SHA256) throws {
        var at = start
        while at < start + count {
            try Task.checkCancellation()
            let want = Int(min(UInt64(Self.chunk), start + count - at))
            let got = pread(fd, buffer.baseAddress, want, off_t(at))
            if got < 0 && errno == EINTR { continue }
            guard got >= 0 else { throw ProbeFailure.unreadable }
            // Shorter than the size says, so it shrank while being read.
            guard got > 0 else { throw ProbeFailure.changed }
            hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<got]))
            at += UInt64(got)
            bytesRead += UInt64(got)
        }
    }
}
