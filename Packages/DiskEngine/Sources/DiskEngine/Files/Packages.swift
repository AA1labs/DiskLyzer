/// Folders that macOS presents as one item, so that removing a file inside breaks the whole.
private let packageExtensions: Set<String> = [
    "app", "appex", "aplibrary", "band", "bundle", "docset", "dsym", "fcpbundle", "framework",
    "imovielibrary", "key", "kext", "logicx", "lrdata", "lrlibrary", "migratedphotolibrary", "mpkg",
    "musiclibrary", "numbers", "pages", "photolibrary", "photoslibrary", "pkg", "playground", "plugin",
    "pvm", "rtfd", "sparsebundle", "tvlibrary", "utm", "vmwarevm", "xcarchive", "xcodeproj",
    "xcworkspace", "xpc",
]

func isPackageName(_ name: String) -> Bool {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
    return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
}

extension DiskSnapshot {
    func nodeName(_ id: NodeID) -> String {
        let node = nodes[Int(id)]
        return String(decoding: names[Int(node.nameAt)..<Int(node.nameAt) + Int(node.nameLength)], as: UTF8.self)
    }

    /// The outermost package folder below the scanned folder that holds `id`.
    public func enclosingPackage(of id: NodeID) -> NodeID? {
        ancestors(of: id).dropFirst().dropLast().first { isPackageName(nodeName($0)) }
    }

    /// Whether the item is in a place that is never offered for removal, or in a Git repository.
    public func isInProtectedPlace(_ id: NodeID) -> Bool {
        let chain = ancestors(of: id)
        guard let own = chain.last else { return false }
        return !nodes[Int(own)].flags.isDisjoint(with: [.protectedSubtree, .protectedExact])
            || chain.contains { nodes[Int($0)].flags.contains(.checkout) }
    }
}
