import DiskEngine
import Foundation

/// The words about a disk. Only what macOS reported is said.
enum DiskWording {
    /// Such as "494.4 GB encrypted startup disk".
    static func description(total: UInt64, traits: VolumeTraits, locale: Locale = .current) -> String {
        [total > 0 ? Format.bytes(total, locale: locale) : nil, traits.isEncrypted ? "encrypted" : nil, kind(traits)]
            .compactMap { $0 }.joined(separator: " ")
    }

    private static func kind(_ traits: VolumeTraits) -> String {
        if traits.isStartup { return "startup disk" }
        if traits.isDiskImage { return "disk image" }
        if traits.isNetwork { return "network disk" }
        if traits.isInternal == false { return "external disk" }
        if traits.isRemovable { return "removable disk" }
        return traits.isInternal == true ? "internal disk" : "disk"
    }

    static func ejectHelp(name: String, others: [String]) -> String {
        others.isEmpty ? "Eject \(name)" : "Also ejects \(others.formatted(.list(type: .and))), on the same device"
    }
}
