import Foundation

/// Splits at the `/` byte. Splitting a String would miss a separator that a combining
/// character after it joins into one grapheme.
func pathComponents(_ path: String) -> [String] {
    path.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
}

/// Whether `path` is `folder` or lies below it, byte for byte.
func isPath(_ path: String, within folder: String) -> Bool {
    path.utf8.elementsEqual(folder.utf8) || path.utf8.starts(with: (folder + "/").utf8)
}

/// A moment as the file system records it.
struct Stamp: Comparable, Hashable, Sendable {
    var seconds: Int
    var nanoseconds: Int

    static func now() -> Stamp {
        var time = timespec()
        clock_gettime(CLOCK_REALTIME, &time)
        return Stamp(seconds: time.tv_sec, nanoseconds: time.tv_nsec)
    }

    static func < (a: Stamp, b: Stamp) -> Bool { (a.seconds, a.nanoseconds) < (b.seconds, b.nanoseconds) }
}
