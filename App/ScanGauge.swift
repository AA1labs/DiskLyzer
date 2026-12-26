/// How far a running scan is, as far as that can be known. It never goes back.
struct ScanGauge: Equatable, Sendable {
    /// Found files never add up to exactly what the volume calls used, so a running scan stops here.
    static let most = 0.99
    static let empty = ScanGauge(share: nil)

    /// The share of the volume's used space that has been found. Nil with nothing to compare with,
    /// as for a folder.
    let share: Double?

    var percent: Int? {
        // 0.29 * 100 is a hair under 29.
        share.map { Int($0 * 100 + 0.000_001) }
    }

    func taking(found: UInt64, used: UInt64?) -> ScanGauge {
        guard let used, used > 0 else { return self }
        return ScanGauge(share: max(share ?? 0, min(Double(found) / Double(used), Self.most)))
    }

    /// Nil for figures that make no sense, such as a volume that reports no size.
    static func used(total: UInt64, free: UInt64) -> UInt64? { total > free ? total - free : nil }
}
