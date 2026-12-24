// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).

/// Files and folders that say what the folder around them is.
struct Marks: OptionSet, Sendable {
    var rawValue: UInt16

    static let git = Marks(rawValue: 1)
    static let cargo = Marks(rawValue: 2)
    static let package = Marks(rawValue: 4)
    static let venv = Marks(rawValue: 8)
    static let cacheTag = Marks(rawValue: 16)
    static let pubspec = Marks(rawValue: 32)
    static let gradle = Marks(rawValue: 64)
    static let maven = Marks(rawValue: 128)
    static let podfile = Marks(rawValue: 256)
    static let cmakeCache = Marks(rawValue: 512)
    static let gitHead = Marks(rawValue: 2048)
    static let gitRefs = Marks(rawValue: 4096)
    static let gitObjects = Marks(rawValue: 8192)
    /// Keeps the CMake exclusion for Cargo.toml entries that are not files.
    static let cargoNonFile = Marks(rawValue: 16384)
    /// Bare repositories have no .git child, so the three markers count only together.
    static let bare: Marks = [.gitHead, .gitRefs, .gitObjects]

    /// Runs once per entry on the disk, so the length sorts most of them out.
    static func of(_ name: some Swift.Collection<UInt8>, isRegular: Bool) -> Marks {
        func same(_ want: String) -> Bool { name.elementsEqual(want.utf8) }
        switch name.count {
        case 4:
            // Mixed-case .git names are protected on case-insensitive volumes.
            if name.map({ $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }).elementsEqual(".git".utf8) { return .git }
            return same("HEAD") ? .gitHead : same("refs") ? .gitRefs : []
        case 7: return same("objects") ? .gitObjects : same("pom.xml") ? .maven : same("Podfile") ? .podfile : []
        case 10:
            if same("Cargo.toml") { return isRegular ? .cargo : .cargoNonFile }
            return same("pyvenv.cfg") ? .venv : []
        case 12:
            if same("package.json") { return .package }
            if same("pubspec.yaml") { return .pubspec }
            return same("CACHEDIR.TAG") ? .cacheTag : same("build.gradle") ? .gradle : []
        case 14: return same("CMakeCache.txt") ? .cmakeCache : []
        case 16: return same("build.gradle.kts") ? .gradle : []
        default: return []
        }
    }
}

/// The rule for the folder `name` in `parent` in `grand`. `own` and `beside` are the markers in the
/// folder and next to it. `project` is false inside hidden folders, `Library` and app bundles,
/// where a `node_modules` belongs to an installed program and cannot be built again.
func classify(name: String, parent: String, grand: String, own: Marks, beside: Marks,
              project: Bool) -> Category? {
    if name == "packages" && parent == ".nuget" || name == "_cacache" && parent == "npm-cache" { return .packages }
    if project, let found = classifyInProject(name: name, own: own, beside: beside) { return found }
    return classifyByPlace(name: name, parent: parent, grand: grand, own: own)
}

private func classifyInProject(name: String, own: Marks, beside: Marks) -> Category? {
    if name == "node_modules" && beside.contains(.package) { return .node }
    if name == "target" && (beside.contains(.cargo) || own.contains(.cacheTag)) { return .rust }
    if name == "build" && beside.contains(.pubspec) || name == ".dart_tool" { return .flutter }
    if name == "build" && beside.contains(.gradle) || name == "target" && beside.contains(.maven)
        || name == ".gradle" && !beside.isDisjoint(with: [.git, .gradle]) { return .java }
    if name == "Pods" && beside.contains(.podfile) { return .xcode }
    if own.contains(.cmakeCache) && own.isDisjoint(with: [.git, .package, .cargo, .cargoNonFile]) { return .cpp }
    if [".next", ".nuxt", ".turbo", ".svelte-kit", ".parcel-cache", ".angular"].contains(name) { return .web }
    if own.contains(.venv)
        || ["__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox"].contains(name) { return .python }
    if name == ".terraform" { return .terraform }
    return nil
}

private func classifyByPlace(name: String, parent: String, grand: String, own: Marks) -> Category? {
    if name == ".Trash" && grand == "Users" { return .trash }
    if name == "mod" && parent == "pkg" && grand == "go" { return .go }
    if (name == "registry" || name == "git") && parent == ".cargo" { return .packages }
    if name == "caches" && parent == ".gradle" || name == "repository" && parent == ".m2" { return .java }
    if name == "_cacache" && parent == ".npm" || name == "store" && parent == "pnpm" || name == ".pnpm-store"
        || name == "cache" && parent == "install" && grand == ".bun" || name == ".pub-cache" { return .packages }
    if name == "DerivedData" && parent == "Xcode" || name == "iOS DeviceSupport" && parent == "Xcode"
        || name == "Caches" && parent == "CoreSimulator" { return .xcode }
    if name == "models" && (parent == ".ollama" || parent == ".lmstudio")
        || name == "huggingface" && parent == ".cache" { return .models }
    if parent == "Caches" && grand == "Library" || parent == ".cache" {
        if name == "go-build" { return .go }
        let downloads = ["Homebrew", "pnpm", "Yarn", "pip", "uv", "node-gyp", "ms-playwright"]
        return downloads.contains(name) ? .packages : .caches
    }
    if own.contains(.cacheTag)
        || ["Code Cache", "GPUCache", "Cache_Data", "CachedData", "CacheStorage"].contains(name) { return .caches }
    return nil
}

/// Whether projects can live in the folder `name`, given the answer for its parent. A git checkout
/// is always a project. A `node_modules` that is not flagged itself has lost its project.
func holdsProjects(_ name: String, own: Marks, parent: Bool) -> Bool {
    if own.contains(.git) { return true }
    if !parent { return false }
    return !name.hasPrefix(".") && name != "Library" && name != "System" && name != "extensions"
        && name != "node_modules" && !name.hasSuffix(".app")
}
