import Foundation

/// Device numbers can change after a restart, while a volume's UUID stays.
public struct VolumeIdentifiers: Sendable {
    /// What an unrecognised device becomes. No file has it, so nothing on it can be removed.
    static let unknownDevice: Int32 = -1

    let uuid: @Sendable (Int32) -> UUID?
    let device: @Sendable (UUID) -> Int32?

    public init(uuid: @escaping @Sendable (Int32) -> UUID?, device: @escaping @Sendable (UUID) -> Int32?) {
        self.uuid = uuid
        self.device = device
    }

    /// The local volumes mounted now. Network volumes are not asked, as a dead one would hang.
    public static func mounted() -> VolumeIdentifiers {
        let table = mountedTable()
        return VolumeIdentifiers(
            uuid: { device in table.first { $0.device == device }?.uuid },
            device: { uuid in table.first { $0.uuid == uuid }?.device })
    }

    private static func mountedTable() -> [(device: Int32, uuid: UUID)] {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        defer { free(list) }
        guard let list, count > 0 else { return [] }
        return (0..<Int(count)).compactMap { index in
            var mount = list[index]
            guard mount.f_flags & UInt32(MNT_LOCAL) != 0 else { return nil }
            let path = withUnsafeBytes(of: &mount.f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            var info = stat()
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard stat(path, &info) == 0,
                  let text = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
                  let uuid = UUID(uuidString: text) else { return nil }
            return (info.st_dev, uuid)
        }
    }
}
