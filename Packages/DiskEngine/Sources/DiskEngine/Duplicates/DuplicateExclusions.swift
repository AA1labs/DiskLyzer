import Foundation

/// Why a file is left out of the duplicate search.
public enum DuplicateExclusion: Sendable, Equatable {
    case trash, package, gitCheckout, protected, nodeModules, systemFolder, safeCache
}

/// Decides which files may be offered as duplicates. Removing a copy from any of these places
/// could break a program or a project.
struct DuplicateExclusions {
    private let snapshot: DiskSnapshot
    /// What the scanned folder and everything above it say about all files.
    private let rootReason: DuplicateExclusion?

    init(_ snapshot: DiskSnapshot) {
        self.snapshot = snapshot
        rootReason = Self.reason(forRoot: snapshot.rootPath)
    }

    func reason(for id: NodeID) -> DuplicateExclusion? {
        if let rootReason { return rootReason }
        let folders = snapshot.ancestors(of: id).dropFirst().dropLast()
        for folder in folders {
            let node = snapshot.nodes[Int(folder)]
            if let found = Self.reason(forName: snapshot.nodeName(folder)) { return found }
            if node.flags.contains(.checkout) { return .gitCheckout }
            if node.category?.verdict == .safe { return .safeCache }
        }
        return snapshot.isInProtectedPlace(id) ? .protected : nil
    }

    private static func reason(forName name: String) -> DuplicateExclusion? {
        switch name.lowercased() {
        case ".trash", ".trashes": .trash
        case "node_modules": .nodeModules
        case ".git": .gitCheckout
        // Application data and keys, wherever they are.
        case "library", "system", ".ssh", ".gnupg": .systemFolder
        default: isPackageName(name) ? .package : nil
        }
    }

    /// A scan can start inside a repository, a package or a cache, which its nodes do not show.
    private static func reason(forRoot root: String) -> DuplicateExclusion? {
        var path = ""
        var parent = "", grand = ""
        for part in pathComponents(root) {
            path += "/" + part
            if let found = reason(forName: part) { return found }
            var info = stat()
            if lstat(path + "/.git", &info) == 0 { return .gitCheckout }
            let category = classify(name: part, parent: parent, grand: grand, own: [], beside: [], project: false)
            if category?.verdict == .safe { return .safeCache }
            (parent, grand) = (part, parent)
        }
        return nil
    }
}
