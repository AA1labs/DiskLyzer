import Foundation

public struct VolumeInfo: Identifiable, Sendable {
    public let url: URL
    public let name: String
    public let total, free, freeWithPurgeable: UInt64
    public var id: URL { url }

    /// The volumes a user can see. A volume whose sizes cannot be read is left out.
    public static func mounted() -> [VolumeInfo] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  let total = values.volumeTotalCapacity, total > 0,
                  let free = values.volumeAvailableCapacity else { return nil }
            let purgeable = values.volumeAvailableCapacityForImportantUsage ?? 0
            return VolumeInfo(
                url: url, name: values.volumeName ?? url.lastPathComponent, total: UInt64(total),
                free: UInt64(max(free, 0)), freeWithPurgeable: UInt64(max(purgeable, Int64(free), 0)))
        }
    }
}
