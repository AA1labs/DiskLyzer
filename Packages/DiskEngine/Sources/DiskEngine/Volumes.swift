import Foundation

public struct VolumeInfo: Identifiable, Sendable {
    public let url: URL
    public let name: String
    public let total, free, freeWithPurgeable: UInt64
    public var traits: VolumeTraits
    public var id: URL { url }

    public init(url: URL, name: String, total: UInt64, free: UInt64, freeWithPurgeable: UInt64,
                traits: VolumeTraits = VolumeTraits()) {
        self.url = url
        self.name = name
        self.total = total
        self.free = free
        self.freeWithPurgeable = freeWithPurgeable
        self.traits = traits
    }

    /// The volumes a user can see. A volume whose sizes cannot be read is left out. A network disk
    /// is never asked anything, since a dead one does not answer: its figures are the kernel's.
    public static func mounted() -> [VolumeInfo] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return listing(urls, table: MountEntry.current(), read: local)
    }

    static func listing(_ urls: [URL], table: [MountEntry],
                        read: (URL, [MountEntry]) -> VolumeInfo?) -> [VolumeInfo] {
        urls.compactMap { url in
            guard let entry = table.first(where: { $0.path == url.path }), !entry.isLocal else {
                return read(url, table)
            }
            guard entry.total > 0 else { return nil }
            return VolumeInfo(url: url, name: url.lastPathComponent, total: entry.total, free: entry.free,
                              freeWithPurgeable: entry.free, traits: VolumeTraits(isNetwork: true))
        }
    }

    private static func local(_ url: URL, table: [MountEntry]) -> VolumeInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let free = values.volumeAvailableCapacity else { return nil }
        let purgeable = values.volumeAvailableCapacityForImportantUsage ?? 0
        return VolumeInfo(
            url: url, name: values.volumeName ?? url.lastPathComponent, total: UInt64(total),
            free: UInt64(max(free, 0)), freeWithPurgeable: UInt64(max(purgeable, Int64(free), 0)),
            traits: .read(url, table: table))
    }
}
