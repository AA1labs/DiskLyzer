import Foundation
import Testing
@testable import DiskEngine

@Suite struct ClassifyTests {
    private func kind(_ name: String, _ parent: String, _ grand: String,
                      own: Marks = [], beside: Marks = [], project: Bool = true) -> DiskEngine.Category? {
        classify(name: name, parent: parent, grand: grand, own: own, beside: beside, project: project)
    }

    @Test func buildFoldersNeedTheFileThatRebuildsThem() {
        #expect(kind("node_modules", "app", "work", beside: .package) == .node)
        #expect(kind("node_modules", "app", "work") == nil)
        #expect(kind("target", "app", "work", beside: .cargo) == .rust)
        #expect(kind("target", "app", "work", own: .cacheTag) == .rust)
        #expect(kind("target", "app", "work", beside: .maven) == .java)
        #expect(kind("target", "photos", "work") == nil)
        #expect(kind("build", "app", "work", beside: .pubspec) == .flutter)
        #expect(kind("build", "app", "work", beside: .gradle) == .java)
        #expect(kind("build", "app", "work", beside: .package) == nil)
        #expect(kind("out", "app", "work", own: .cmakeCache) == .cpp)
        #expect(kind("app", "work", "me", own: [.cmakeCache, .git]) == nil)
        #expect(kind("out", "app", "src", own: [.cmakeCache, .cargoNonFile]) == nil)
        #expect(kind("Pods", "app", "work", beside: .podfile) == .xcode)
    }

    @Test func everyCategoryHasARule() {
        #expect(kind(".next", "app", "work") == .web)
        #expect(kind(".venv", "app", "work", own: .venv) == .python)
        #expect(kind("__pycache__", "app", "work") == .python)
        #expect(kind(".terraform", "app", "work") == .terraform)
        #expect(kind("mod", "pkg", "go", project: false) == .go)
        #expect(kind("go-build", "Caches", "Library", project: false) == .go)
        #expect(kind("Homebrew", "Caches", "Library", project: false) == .packages)
        #expect(kind("registry", ".cargo", "me", project: false) == .packages)
        #expect(kind("repository", ".m2", "me", project: false) == .java)
        #expect(kind("cache", "install", ".bun", project: false) == .packages)
        #expect(kind("DerivedData", "Xcode", "Developer", project: false) == .xcode)
        #expect(kind("iOS DeviceSupport", "Xcode", "Developer", project: false) == .xcode)
        #expect(kind("huggingface", ".cache", "me", project: false) == .models)
        #expect(kind("models", ".ollama", "me", project: false) == .models)
        #expect(kind("Caches", "Library", "me", project: false) == nil)
        #expect(kind("thing", "Caches", "Library", project: false) == .caches)
        #expect(kind("GPUCache", "x", "y", project: false) == .caches)
        #expect(kind(".Trash", "me", "Users", project: false) == .trash)
        #expect(kind("node_modules", "ext", "extensions", beside: .package, project: false) == nil)
    }

    @Test func installedProgramsHoldNoProjects() {
        #expect(!holdsProjects("Slack.app", own: [], parent: true))
        #expect(!holdsProjects(".vscode", own: [], parent: true))
        #expect(!holdsProjects("node_modules", own: [], parent: true))
        #expect(!holdsProjects("Library", own: [], parent: true))
        #expect(holdsProjects("agent-1", own: .git, parent: false))
        #expect(holdsProjects("src", own: [], parent: true))
    }

    @Test func markersComeFromNames() {
        #expect(Marks.of(Array(".GiT".utf8), isRegular: false) == .git)
        #expect(Marks.of(Array("Cargo.toml".utf8), isRegular: false) == .cargoNonFile)
        #expect(Marks.of(Array("Cargo.toml".utf8), isRegular: true) == .cargo)
        #expect(Marks.of(Array("build.gradle.kts".utf8), isRegular: true) == .gradle)
        #expect(Marks.of(Array("readme".utf8), isRegular: true) == [])
    }

    @Test func verdictsFollowTheSpec() {
        for category in DiskEngine.Category.allCases {
            let checkFirst: [DiskEngine.Category] = [.python, .models, .caches, .trash]
            #expect(category.verdict == (checkFirst.contains(category) ? .checkFirst : .safe))
            #expect(!category.label.isEmpty && !category.remedy.isEmpty && !category.reason.isEmpty)
        }
    }
}

@Suite struct RuleScanTests {
    @Test func flagsProblemsAndKeepsCheckouts() async throws {
        let fx = try Fixture()
        try fx.write("app/package.json", "{}")
        try fx.file("app/node_modules/a/index.js", size: 2_000_000)
        try fx.write("app/node_modules/a/package.json", "{}")
        try fx.file("app/node_modules/a/node_modules/b/index.js")
        try fx.folder("app/.git")
        try fx.file("photos/target/one.jpg", size: 100)
        try fx.file("Developer/Xcode/iOS DeviceSupport/x", size: 100)
        let snap = try await fx.scan()

        let modules = try #require(snap.node("app/node_modules"))
        #expect(modules.assessment?.verdict == .safe)
        #expect(modules.assessment?.category == .node)
        #expect(modules.assessment?.remedy == DiskEngine.Category.node.remedy)
        #expect(snap.node("app")?.assessment?.verdict == .keep)
        #expect(snap.node("app")?.assessment?.category == nil)
        #expect(snap.node("app/node_modules/a/node_modules")?.assessment == nil)
        #expect(snap.node("photos/target")?.assessment == nil)
        #expect(snap.node("Developer/Xcode/iOS DeviceSupport")?.assessment?.verdict == .checkFirst)
        #expect(snap.containsProtected(0))
        #expect(!snap.containsProtected(modules.id))
        #expect(snap.problems(in: 0).map(\.name) == ["node_modules", "iOS DeviceSupport"])
        #expect(snap.problems(in: try #require(snap.node("Developer")).id).count == 1)
        #expect(snap.problems(in: modules.id).map(\.id) == [modules.id])
        #expect(snap.removing(modules.id).problems(in: 0).count == 1)
    }

    @Test func checkoutsInsideAFlaggedFolderRemoveTheFlag() async throws {
        let fx = try Fixture()
        try fx.file(".next/sub/repo/.git/config")
        for name in ["HEAD", "refs/x", "objects/y"] { try fx.file(".turbo/backup.git/\(name)") }
        try fx.file(".parcel-cache/nested/.GiT/config")
        try fx.write(".svelte-kit/sub/.git", "gitdir: elsewhere")
        try fx.file(".nuxt/HEAD")
        let snap = try await fx.scan()
        #expect(snap.problems(in: 0).map(\.name) == [".nuxt"])
        #expect(snap.node(".next/sub/repo")?.assessment?.verdict == .keep)
        #expect(snap.node(".turbo/backup.git")?.assessment?.verdict == .keep)
        #expect(snap.node(".turbo/backup.git/objects")?.assessment?.verdict == .keep)
        #expect(snap.node(".next")?.assessment == nil)
    }

    @Test func cacheTagsNeedTheRealHeader() async throws {
        let fx = try Fixture()
        let header = "Signature: 8a477f597d28d172789f06886806bc55\n# cache"
        for name in ["valid", "invalid", "short", "linked", "directory"] { try fx.file("\(name)/data") }
        try fx.write("valid/CACHEDIR.TAG", header)
        try fx.file("invalid/CACHEDIR.TAG", size: 100)
        try fx.write("short/CACHEDIR.TAG", "Sig")
        #expect(symlink(fx.path("valid/CACHEDIR.TAG"), fx.path("linked/CACHEDIR.TAG")) == 0)
        try fx.folder("directory/CACHEDIR.TAG")
        let snap = try await fx.scan()
        #expect(snap.problems(in: 0).map(\.name) == ["valid"])
    }

    @Test func anIncompleteFolderIsNeverFlagged() async throws {
        let fx = try Fixture()
        try fx.file(".next/visible", size: 100)
        try fx.file(".next/sub/private/data", size: 100)
        try fx.file(".nuxt/file", size: 100)
        #expect(chmod(fx.path(".next/sub/private"), 0) == 0)
        let snap = try await fx.scan()
        #expect(snap.problems(in: 0).map(\.name) == [".nuxt"])
        #expect(snap.node(".next")?.assessment == nil)
        #expect(chmod(fx.path(".next/sub/private"), 0o755) == 0)
        #expect(try await fx.scan().problems(in: 0).count == 2)
    }

    @Test func theRealAncestorsOfTheRootNameItsChildren() async throws {
        let fx = try Fixture()
        try fx.file("Xcode/DerivedData/x", size: 100)
        #expect(try await fx.scan("Xcode").node("DerivedData")?.assessment?.category == .xcode)
    }
}
