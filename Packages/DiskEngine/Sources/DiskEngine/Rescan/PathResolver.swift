import Foundation

/// Finds the old node of a changed folder by walking its names as raw bytes.
struct PathResolver {
    private static let data = Array("/System/Volumes/Data".utf8)

    private let tree: DiskSnapshot
    private let root: [UInt8]
    private var folders: [NodeID: [ArraySlice<UInt8>: NodeID]] = [:]

    init(_ tree: DiskSnapshot) {
        self.tree = tree
        root = Self.plain(Array(tree.rootPath.utf8))
    }

    private static func plain(_ path: [UInt8]) -> [UInt8] {
        guard path.starts(with: data) else { return path }
        let rest = path.dropFirst(data.count)
        if rest.isEmpty { return [UInt8(ascii: "/")] }
        return rest.first == UInt8(ascii: "/") ? Array(rest) : path
    }

    /// The deepest folder found, and whether it is the one named. Nil outside the root.
    mutating func resolve(_ path: [UInt8]) -> (id: NodeID, isExact: Bool)? {
        let path = Self.plain(path)
        let slash = UInt8(ascii: "/")
        let prefix = root.last == slash ? root : root + [slash]
        if path == root { return (0, true) }
        guard path.starts(with: prefix) else { return nil }
        var at: NodeID = 0
        var walked = prefix
        for part in path.dropFirst(prefix.count).split(separator: slash) {
            walked += part
            guard let next = children(of: at)[part] ?? respelled(part, in: at, path: walked) else { return (at, false) }
            at = next
            walked.append(slash)
        }
        return (at, true)
    }

    private mutating func children(of id: NodeID) -> [ArraySlice<UInt8>: NodeID] {
        if let known = folders[id] { return known }
        var out: [ArraySlice<UInt8>: NodeID] = [:]
        for child in tree.listed(id) where tree.nodes[Int(child)].flags.contains(.folder) {
            out[ArraySlice(Array(tree.nameSlice(child)))] = child
        }
        folders[id] = out
        return out
    }

    /// The same folder written in another case or Unicode form.
    private mutating func respelled(_ part: ArraySlice<UInt8>, in id: NodeID, path: [UInt8]) -> NodeID? {
        guard let now = FolderFacts(path: path) else { return nil }
        let wanted = String(decoding: part, as: UTF8.self).lowercased()
        return children(of: id).first {
            tree.nodes[Int($0.value)].inode == now.inode && tree.nodes[Int($0.value)].device == now.device
                && String(decoding: $0.key, as: UTF8.self).lowercased() == wanted
        }?.value
    }
}
