import DiskArbitration
import Foundation
import IOKit

/// What macOS reports about a volume. Anything it does not say stays false or nil.
public struct VolumeTraits: Sendable, Equatable {
    public var isStartup = false
    /// The startup disk and everything else on its device.
    public var isOnStartupDevice = false
    public var isEncrypted = false
    public var isDiskImage = false
    public var isNetwork = false
    public var isInternal: Bool?
    public var isEjectable = false
    public var isRemovable = false
    /// The same for all volumes that leave together. Nil when unknown.
    public var device: String?

    public init(isStartup: Bool = false, isOnStartupDevice: Bool = false, isEncrypted: Bool = false,
                isDiskImage: Bool = false, isNetwork: Bool = false, isInternal: Bool? = nil,
                isEjectable: Bool = false, isRemovable: Bool = false, device: String? = nil) {
        self.isStartup = isStartup
        self.isOnStartupDevice = isOnStartupDevice
        self.isEncrypted = isEncrypted
        self.isDiskImage = isDiskImage
        self.isNetwork = isNetwork
        self.isInternal = isInternal
        self.isEjectable = isEjectable
        self.isRemovable = isRemovable
        self.device = device
    }

    public var canEject: Bool { !isStartup && !isOnStartupDevice && (isEjectable || isRemovable) }

    /// "disk3" for "/dev/disk3s3s1".
    static func wholeDisk(_ source: String) -> String? {
        guard source.hasPrefix("/dev/disk") else { return nil }
        return "disk" + source.dropFirst("/dev/disk".count).prefix(while: \.isNumber)
    }
}

extension VolumeTraits {
    /// For local volumes only.
    static func read(_ url: URL, table: [MountEntry]) -> VolumeTraits {
        let values = try? url.resourceValues(forKeys: [
            .volumeIsEncryptedKey, .volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
        ])
        let isStartup = url.path == "/"
        let source = table.first { $0.path == url.path }?.source
        let startup = table.first { $0.path == "/" }?.source
        // The startup volume is sealed, and it is its data volume that FileVault encrypts.
        let data = isStartup ? table.first { $0.path == "/System/Volumes/Data" }?.source : source
        let description = source.flatMap(describe) ?? [:]
        let device = description[kDADiskDescriptionDevicePathKey as String] as? String
            ?? source.flatMap(wholeDisk)
        let startupDevice = startup.flatMap(describe)?[kDADiskDescriptionDevicePathKey as String] as? String
            ?? startup.flatMap(wholeDisk)
        return VolumeTraits(
            isStartup: isStartup,
            isOnStartupDevice: isStartup || (device != nil && device == startupDevice),
            isEncrypted: values?.volumeIsEncrypted == true || data.map(isEncryptedMedia) == true,
            isDiskImage: description[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image",
            isInternal: values?.volumeIsInternal,
            isEjectable: values?.volumeIsEjectable == true,
            isRemovable: values?.volumeIsRemovable == true,
            device: device)
    }

    private static func describe(_ source: String) -> [String: Any]? {
        guard source.hasPrefix("/dev/"), let session = DASessionCreate(nil),
              let disk = DADiskCreateFromBSDName(nil, session, source) else { return nil }
        return DADiskCopyDescription(disk) as? [String: Any]
    }

    /// APFS says this on the volume's registry entry, where the resource value does not.
    private static func isEncryptedMedia(_ source: String) -> Bool {
        guard source.hasPrefix("/dev/"),
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, String(source.dropFirst("/dev/".count)))
        else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "Encrypted" as CFString, nil, 0)
        return value?.takeRetainedValue() as? Bool == true
    }
}

/// One line of the kernel's mount table, read without asking any volume.
struct MountEntry: Sendable {
    let path, source: String
    let isLocal: Bool
    let total, free: UInt64

    static func current() -> [MountEntry] {
        var pointer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&pointer, MNT_NOWAIT)
        guard count > 0, let entries = pointer else { return [] }
        defer { Darwin.free(entries) }
        return UnsafeBufferPointer(start: entries, count: Int(count)).map { entry in
            var copy = entry
            let block = UInt64(entry.f_bsize)
            return MountEntry(
                path: string(&copy.f_mntonname), source: string(&copy.f_mntfromname),
                isLocal: entry.f_flags & UInt32(MNT_LOCAL) != 0,
                total: entry.f_blocks * block, free: entry.f_bavail * block)
        }
    }

    private static func string<T>(_ tuple: inout T) -> String {
        withUnsafeBytes(of: &tuple) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
