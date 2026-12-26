import CoreServices
import Foundation

/// What a scan records about the Mac, and the limits of a rescan. Tests replace parts of it.
struct ScanEnvironment: Sendable {
    var build = ScanEnvironment.osBuild
    var volumeEvents: @Sendable (Int32) -> UUID? = { device in
        FSEventsCopyUUIDForDevice(device).flatMap { UUID(uuidString: CFUUIDCreateString(nil, $0) as String) }
    }
    var now: @Sendable () -> Date = { Date() }
    var eventID: @Sendable () -> UInt64 = { FSEventsGetCurrentEventId() }
    /// The share of folders that may have changed.
    var changeLimit = 1.0 / 3
    var uncertainLimit: UInt64 = 50_000_000
    /// How long a scan can be built upon after the last one that read everything.
    var fullScanAge: TimeInterval = 7 * 86400

    /// The system volume is sealed, so it changes only with the build.
    private static let osBuild: String = {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }()

    func origin(of device: Int32, through: UInt64? = nil, lastFull: Date? = nil) -> ScanOrigin {
        ScanOrigin(eventID: through ?? eventID(), volumeEvents: volumeEvents(device), build: build, lastFull: lastFull ?? now())
    }

    /// Whether the folder that `old` was made from can be rescanned from it.
    func allows(_ old: DiskSnapshot, root: FileIdentity) -> Bool {
        guard let recipe = old.recipe, old.identity(of: 0) == root,
              !build.isEmpty, recipe.origin.build == build,
              let events = volumeEvents(root.device), recipe.origin.volumeEvents == events else { return false }
        let age = now().timeIntervalSince(recipe.origin.lastFull)
        guard age >= -60, age <= fullScanAge else { return false }
        var data = stat()
        let devices = [root.device, lstat("/System/Volumes/Data", &data) == 0 ? data.st_dev : root.device]
        return old.nodes.allSatisfy { devices.contains($0.device) }
    }
}
