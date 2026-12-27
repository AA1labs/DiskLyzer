import DiskEngine

/// What the app says about each cache. Only what is certain.
struct QuickCleanGuide {
    let title: String
    /// One line for the row.
    let summary: String
    let madeBy: String
    /// What happens if it is removed, and how it comes back.
    let removal: String
    /// Whether it costs a slower build or a new download.
    let cost: String
    let loses: String

    private static let download = "A new download when it is needed."
    private static let nothing = "Nothing you made. Installed software stays."

    private static func packages(_ title: String, _ tool: String, again: String,
                                 loses: String = nothing) -> QuickCleanGuide {
        QuickCleanGuide(title: title, summary: "Packages \(tool) downloaded and kept for next time.", madeBy: tool,
                        removal: "\(tool) downloads them again \(again).", cost: download, loses: loses)
    }

    private static let pip = packages("pip cache", "pip", again: "at the next pip install")
    private static let uv = packages(
        "uv cache", "uv", again: "at the next uv install",
        loses: "If you set uv to link packages by symlink, those environments must be installed again.")
    private static let pnpm = packages("pnpm cache", "pnpm", again: "at the next pnpm install")
    private static let store = packages("pnpm store", "pnpm", again: "at the next pnpm install",
                                        loses: "Projects already installed keep their files.")
    private static let nodeGyp = QuickCleanGuide(
        title: "Node headers", summary: "Node headers used to build native add-ons.", madeBy: "node-gyp",
        removal: "node-gyp downloads them again at the next native build.", cost: download, loses: nothing)
    private static let goBuild = QuickCleanGuide(
        title: "Go build cache", summary: "Compiled Go packages kept to build faster.", madeBy: "Go",
        removal: "go build makes it again.", cost: "A slower next build.", loses: "Cached test results.")

    /// One entry for each fixed place, by its path below the home folder.
    static let safe: [String: QuickCleanGuide] = [
        "Library/Developer/Xcode/DerivedData": QuickCleanGuide(
            title: "Xcode build data", summary: "Build products and indexes of your Xcode projects.", madeBy: "Xcode",
            removal: "Xcode makes it again when you next open and build a project.",
            cost: "A slower next build and indexing.", loses: "Old build logs and test results. No source files."),
        "Library/Developer/CoreSimulator/Caches": QuickCleanGuide(
            title: "Simulator caches", summary: "Caches of the Apple simulators.", madeBy: "Xcode's simulators",
            removal: "They are made again when a simulator next runs.", cost: "A slower first start of a simulator.",
            loses: "Nothing you made."),
        "Library/Caches/Homebrew": packages("Homebrew downloads", "Homebrew", again: "when you install or upgrade"),
        "Library/Caches/pip": pip,
        ".cache/pip": pip,
        "Library/Caches/uv": uv,
        ".cache/uv": uv,
        "Library/Caches/pnpm": pnpm,
        ".cache/pnpm": pnpm,
        "Library/Caches/Yarn": packages("Yarn cache", "Yarn", again: "at the next yarn install"),
        "Library/Caches/node-gyp": nodeGyp,
        ".cache/node-gyp": nodeGyp,
        "Library/Caches/ms-playwright": QuickCleanGuide(
            title: "Playwright browsers", summary: "Browsers that Playwright tests run in.", madeBy: "Playwright",
            removal: "Run `npx playwright install` to get them back (`playwright install` for Python). "
                + "Until then Playwright cannot start a browser.",
            cost: download, loses: nothing),
        "Library/Caches/go-build": goBuild,
        ".cache/go-build": goBuild,
        ".npm/_cacache": packages("npm cache", "npm", again: "at the next npm install"),
        ".pnpm-store": store,
        "Library/pnpm/store": store,
        ".bun/install/cache": packages("Bun cache", "Bun", again: "at the next bun install"),
        ".cargo/registry": packages("Cargo registry", "Cargo", again: "at the next build, or with `cargo fetch`",
                                    loses: "Offline builds fail until the crates are fetched again."),
        ".gradle/caches": QuickCleanGuide(
            title: "Gradle caches", summary: "Libraries Gradle downloaded and results of earlier builds.",
            madeBy: "Gradle", removal: "Gradle downloads and builds them again at the next build.",
            cost: "A new download and a slower next build.", loses: "Offline builds fail until it has run online."),
    ]

    /// For what is not one of the fixed places.
    static func other(_ name: String, item: QuickCleanItem) -> QuickCleanGuide {
        if item.lock == .system { return system(name) }
        if item.kind == .log { return log(name, madeBy: item.appName == nil ? "Not known" : name) }
        if !item.isIdentified { return unknownCache(name) }
        return item.kind == .webCache ? webCache(name) : appCache(name)
    }

    static func appCache(_ name: String) -> QuickCleanGuide {
        QuickCleanGuide(
            title: name, summary: "Cache of \(name). Check before removing.", madeBy: name,
            removal: "Apps usually make their cache again when they next run.",
            cost: "The app may be slower at first, or download things again.",
            loses: "Some apps sign you out or lose offline downloads.")
    }

    static func webCache(_ name: String) -> QuickCleanGuide {
        QuickCleanGuide(
            title: name, summary: "Web cache of \(name). Check before removing.", madeBy: name,
            removal: "The app downloads or builds these files again as it needs them.",
            cost: "Pages may load more slowly at first.", loses: "Pages saved for offline use may be lost.")
    }

    static func unknownCache(_ name: String) -> QuickCleanGuide {
        QuickCleanGuide(
            title: name, summary: QuickCleanRow.unknownWarning, madeBy: "Not known",
            removal: "A cache is usually made again, but DiskLyzer does not know by what.",
            cost: "Not known.", loses: "Not known. Check before removing.")
    }

    static func log(_ name: String, madeBy: String) -> QuickCleanGuide {
        QuickCleanGuide(
            title: name, summary: "Log files older than 30 days.", madeBy: madeBy,
            removal: "Old log files are not written again. New ones start as apps run.",
            cost: "Nothing to download.", loses: "The record of what happened, which can help find a problem.")
    }

    static func system(_ name: String) -> QuickCleanGuide {
        QuickCleanGuide(
            title: name, summary: "Managed by macOS.", madeBy: "macOS or one of Apple's apps",
            removal: "DiskLyzer does not remove it.", cost: "None.", loses: "Nothing, as it stays.")
    }
}
