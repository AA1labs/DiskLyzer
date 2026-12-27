/// A known place in the home folder that a tool fills again by itself.
struct QuickCleanLocation: Sendable {
    /// Relative to the home folder.
    let path: String
    var owners: [String] = []

    /// What the scan's rules call it. Only safe ones are listed, which the tests check.
    var category: Category? {
        let parts = pathComponents(path)
        let above = parts.dropLast()
        return classify(name: parts.last ?? "", parent: above.last ?? "", grand: above.dropLast().last ?? "",
                        own: [], beside: [], project: false)
    }

    /// The running app that uses this folder, if any.
    static func owner(name: String, fixed: [String], running: Set<String>) -> String? {
        ([name] + fixed).first(where: running.contains)
    }

    /// Like `owner`, but a helper of a running app, or the app a helper belongs to, counts too.
    static func inUse(owners: [String], running: Set<String>) -> String? {
        owners.first { owner in
            let wanted = owner.lowercased()
            return running.contains { open in
                let open = open.lowercased()
                return open == wanted || open.hasPrefix(wanted + ".") || wanted.hasPrefix(open + ".")
            }
        }
    }

    /// A running app whose name is one of these, whatever the case.
    static func inUse(names: [String], running: Set<String>) -> String? {
        let wanted = Set(names.map { $0.lowercased() })
        return running.sorted().first { wanted.contains($0.lowercased()) }
    }

    private static let xcode = "com.apple.dt.Xcode"

    /// `go/pkg/mod` is left out: its folders are read-only, so it cannot be deleted.
    /// So are `.m2/repository`, which can hold local builds, and `.pub-cache`, which holds installed tools.
    static let all: [QuickCleanLocation] = [
        .init(path: "Library/Developer/Xcode/DerivedData", owners: [xcode]),
        .init(path: "Library/Developer/CoreSimulator/Caches", owners: [xcode, "com.apple.iphonesimulator"]),
        .init(path: "Library/Caches/Homebrew"),
        .init(path: "Library/Caches/pip"),
        .init(path: "Library/Caches/uv"),
        .init(path: "Library/Caches/pnpm"),
        .init(path: "Library/Caches/Yarn"),
        .init(path: "Library/Caches/node-gyp"),
        .init(path: "Library/Caches/ms-playwright"),
        .init(path: "Library/Caches/go-build"),
        .init(path: ".cache/pip"),
        .init(path: ".cache/uv"),
        .init(path: ".cache/pnpm"),
        .init(path: ".cache/node-gyp"),
        .init(path: ".cache/go-build"),
        .init(path: ".npm/_cacache"),
        .init(path: ".pnpm-store"),
        .init(path: "Library/pnpm/store"),
        .init(path: ".bun/install/cache"),
        .init(path: ".cargo/registry"),
        .init(path: ".gradle/caches"),
    ]
}
