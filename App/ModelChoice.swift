import DiskInsight

/// A provider and one of its models, nil for whatever its CLI is set to use.
struct ModelChoice: Hashable, Sendable {
    private static let shortLength = 24

    let provider: Provider
    let model: String?

    init(_ provider: Provider, _ model: String? = nil) {
        self.provider = provider
        self.model = model
    }

    /// The row in the menu.
    var title: String {
        guard let model else { return "Default" }
        return provider == .claude ? model.capitalized : model
    }

    var label: String { model == nil ? provider.label : "\(provider.label) \(title)" }

    /// Cut in the middle, so that a long name fits the narrowest column.
    var shortLabel: String {
        let full = label
        guard full.count > Self.shortLength else { return full }
        let half = Self.shortLength / 2
        return "\(full.prefix(half))...\(full.suffix(half))"
    }
}
