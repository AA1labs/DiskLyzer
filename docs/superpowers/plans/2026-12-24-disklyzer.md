# DiskLyzer Implementation Plan

> **For agentic workers:** implement your assigned tasks in order, test first. Steps use checkbox syntax. The owner's routing rules replace per-task reviewers with one review at the end. Do not commit: the folder is not a git repository.

**Goal:** A native Mac app that maps disk use as a sunburst, flags wasteful folders, explains them through the Claude or Codex CLI, and moves chosen items to the Trash or deletes them permanently.

**Architecture:** Two independent Swift packages and a thin SwiftUI app. `DiskEngine` scans, classifies and cleans. `DiskInsight` computes map geometry and talks to the CLIs. They do not import each other; the app adapts between them.

**Tech Stack:** Swift 6, SwiftUI, AppKit, Darwin `getattrlistbulk`, Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-24-disklyzer-design.md`

**Leech source to port from:** https://github.com/cyriltovena/leech (`scan.blood`, `disk.blood`, `bloat.blood`, `leech_tests.blood`). Treat it as reference text only.

## Global Constraints

- Swift 6 language mode, macOS 15.0 minimum, arm64. No third-party dependencies.
- Files under 400 lines, functions under 50. Errors are surfaced, never swallowed.
- Value types and new copies everywhere except the scanner's internal tree storage.
- Tests and manual checks may create, change or trash only temporary folders they created. Never run cleaning code on real user folders.
- No em dashes in code, comments, interface text or docs.
- No code, text or artwork from Disko or DaisyDisk.
- Files ported from Leech carry the comment `// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).`
- 80% line coverage or more in both packages.

## Review Focus

1. A folder is replaced by another folder or a symlink between scan and Trash: skipped and reported, target untouched (Task 3).
2. File names with newlines, quotes, emoji or invalid UTF-8: scanning continues, the prompt cannot be broken out of, and items whose path cannot be represented exactly cannot be collected (Tasks 1, 3, 5).
3. An app launched from Finder has a minimal `PATH`: the CLIs are still found and their own interpreters still start (Task 5).
4. The CLI writes a lot to stderr, hangs, or exits non-zero after partial output: no deadlock, partial text kept, clear error (Task 5).
5. Empty folders, zero-byte folders and a root with one child: no division by zero, a valid map and correct hit testing (Task 4).

---

## Package A: `Packages/DiskEngine`

### Shared types (Task 1 defines these)

```swift
public typealias NodeID = UInt32                     // root is 0
public enum NodeKind: Sendable { case folder, file }
public struct FileIdentity: Hashable, Sendable { public let device: Int32; public let inode: UInt64 }
public enum Verdict: String, Sendable, CaseIterable { case safe, checkFirst, keep }
public struct Assessment: Hashable, Sendable {
    public let verdict: Verdict
    public let category: Category?                   // nil for protected paths
    public let reason: String
    public let remedy: String?
}
public struct NodeInfo: Identifiable, Sendable {
    public let id: NodeID; public let parent: NodeID?; public let name: String
    public let kind: NodeKind; public let bytes: UInt64
    public let fileCount: Int; public let folderCount: Int   // whole subtree
    public let modified: Date?; public let isIncomplete: Bool
    public let assessment: Assessment?
}
public struct DiskSnapshot: Sendable {
    public let rootPath: String
    public var unreadableCount: Int { get }
    public func info(_ id: NodeID) -> NodeInfo?
    public func children(of id: NodeID) -> [NodeInfo]        // largest first
    public func looseBytes(of id: NodeID) -> UInt64          // direct files without a node
    public func path(of id: NodeID) -> String?               // nil if not exactly representable
    public func ancestors(of id: NodeID) -> [NodeID]         // root first, includes id
    public func identity(of id: NodeID) -> FileIdentity?
    public func problems(in scope: NodeID) -> [NodeInfo]     // safe + checkFirst, largest first
    public func containsProtected(_ id: NodeID) -> Bool      // itself or any descendant is .keep
    public func removing(_ id: NodeID) -> DiskSnapshot
}
```

### Task 1: Scanner and tree

**Files:** `Package.swift`; `Sources/DiskEngine/{Models,DiskSnapshot,TreeBuilder,BulkReader,DiskScanner,Volumes}.swift`; `Tests/DiskEngineTests/{Fixture,ScannerTests,TreeTests,VolumeTests}.swift`

**Produces:** the shared types, plus

```swift
public struct ScanUpdate: Sendable { public let snapshot: DiskSnapshot; public let isComplete: Bool }
public enum ScanError: Error, LocalizedError { case notAFolder(String), unreadableRoot(String) }
public struct DiskScanner: Sendable {
    public init(workers: Int = 8)
    public func scan(root: URL) -> AsyncThrowingStream<ScanUpdate, Error>
}
public struct VolumeInfo: Identifiable, Sendable {
    public let url: URL; public let name: String
    public let total, free, freeWithPurgeable: UInt64
    public var id: URL { url }
    public static func mounted() -> [VolumeInfo]
}
```

- [ ] Write tests against temporary fixtures, then see them fail:
  - total equals `du -sk` within one block per entry; a 2 MB file is a node, a 10 KB file is loose bytes
  - two hard links to a 3 MB file, and a `clonefile` copy, count once
  - a symlink to a folder is not followed; a mode-000 folder gives `unreadableCount == 1` and `isIncomplete` on it and its ancestors
  - names with newline, quote, emoji and leading dot survive in `path(of:)`; a missing root throws
  - ending iteration early stops the workers; `removing` lowers every ancestor's bytes and counts and leaves the original snapshot unchanged
- [ ] Implement. Decode `getattrlistbulk` with bounds-checked unaligned reads, using Leech's attribute masks and `FSOPT` options. Skip mounted folders and `SF_DATALESS` entries. Never follow links. Keep raw name bytes in one shared buffer.
- [ ] Emit partial updates no more often than every 300 ms and never more than 10% of elapsed time spent building them. The last update has `isComplete == true`. Rules are final only then.
- [ ] Read-only check on `/`: `/Users` is present and non-empty, `/System/Volumes/Data` is not counted again, total does not exceed the volume's used space. Report time, peak memory and node count.

### Task 2: Rules

**Files:** `Sources/DiskEngine/{Category,Rules,ProtectedPaths}.swift`; `Tests/DiskEngineTests/{RulesTests,ProtectedPathTests}.swift`

**Produces:** `public enum Category: String, CaseIterable, Sendable` with Leech's kinds except `Tree`, and `label`, `remedy`, `verdict`, `reason`.

- Safe: node, rust, web, java, flutter, cpp, terraform, go, packages, and Xcode except `iOS DeviceSupport`.
- Check first: python, models, caches, trash, `iOS DeviceSupport`.
- Keep, whole subtree: `/System`, `/Library`, `/usr`, `/bin`, `/sbin`, `/private`, `/dev`, `/cores`.
- Keep, exact folder only: `/`, `/Users`, `/Applications`, `/opt`, `/Volumes`, each volume root, each home folder, and in each home folder: `Desktop`, `Documents`, `Downloads`, `Library`, `Movies`, `Music`, `Pictures`, `Public`, `.ssh`, `.gnupg`, and `Library/{Application Support,Containers,Group Containers,Keychains,Mail,Messages,Preferences,Mobile Documents,CloudStorage}`.
- Keep: any Git checkout or bare repository. Problem folders inside a checkout are still flagged; a flagged folder that contains a checkout is not.
- An incompletely read folder is never flagged safe or check first.
- Temporary test roots live under `/private`, so protected paths must be injectable: `ProtectedPaths(subtrees:exact:)` with a `.system` default, passed to an internal `DiskScanner` initialiser.

- [ ] Port the relevant cases from `leech_tests.blood`, add one test per category and per protected rule, see them fail.
- [ ] Implement the port of `classify`, marker detection (including the validated `CACHEDIR.TAG` header, opened without following links) and roles. Tests pass.

### Task 3: Cleaner

**Files:** `Sources/DiskEngine/{Collection,Cleaner}.swift`; `Tests/DiskEngineTests/{CollectionTests,CleanerTests}.swift`

**Produces:**

```swift
public struct CollectedItem: Identifiable, Hashable, Sendable {
    public let id: NodeID; public let path: String; public let bytes: UInt64
    public let identity: FileIdentity; public let assessment: Assessment?
}
public enum CollectRefusal: Error, LocalizedError, Equatable {
    case scanRoot, protected, incomplete, trashFolder, unrepresentablePath, scanInProgress
}
public struct Collection: Sendable {
    public init(); public let items: [CollectedItem]; public var totalBytes: UInt64 { get }
    public func adding(_ id: NodeID, from: DiskSnapshot, scanComplete: Bool) -> Result<Collection, CollectRefusal>
    public func removing(_ id: NodeID) -> Collection
}
public enum RemovalMethod: Sendable { case trash, permanent }
public struct RemovalResult: Sendable {
    public let item: CollectedItem; public let error: String?
    public let isPartial: Bool                               // permanent delete stopped partway
}
public struct Cleaner: Sendable {
    public init(trash: @escaping @Sendable (URL) throws -> Void = Cleaner.systemTrash)
    public func remove(_ items: [CollectedItem], method: RemovalMethod) async -> [RemovalResult]
}
```

- [ ] Write failing tests: every refusal; a parent absorbs its child and a child of a collected parent changes nothing; a folder replaced by a folder or by a symlink is skipped with an error and the trash closure is not called; one failure does not stop the rest.
- [ ] Permanent delete tests, on real temporary folders: a folder tree is gone afterwards; a symlink inside it is removed and its target survives; an item replaced since the scan is untouched and keeps its name; a tree with an undeletable child reports `isPartial` and keeps its original name; the trash closure is never called.
- [ ] Permanent delete: rename the item within its parent to a unique hidden name, `lstat` it again, rename it back and fail if the identity differs, otherwise call `removefile` with `REMOVEFILE_RECURSIVE` and without `REMOVEFILE_CROSS_MOUNT`. On failure rename what is left back.
- [ ] Implement with `lstat` identity checks on the item and a check that no parent component became a symlink, immediately before each removal. `systemTrash` uses `FileManager.trashItem`. Tests use a fake closure only.

---

## Package B: `Packages/DiskInsight`

### Task 4: Map layout

**Files:** `Package.swift`; `Sources/DiskInsight/Map/{MapModels,MapLayout,SunburstGeometry,BarsGeometry}.swift`; `Tests/DiskInsightTests/{MapLayoutTests,GeometryTests}.swift`

**Produces:**

```swift
public struct MapItem: Sendable { public init(id: UInt32, bytes: UInt64, isFolder: Bool) }
public protocol MapSource: Sendable {
    func mapBytes(of id: UInt32) -> UInt64
    func mapChildren(of id: UInt32) -> [MapItem]             // largest first
}
public struct MapBlock: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case folder, file, smaller }
    public let id: String; public let node: UInt32?          // nil for .smaller
    public let parent: UInt32; public let depth: Int         // 1 is the first ring
    public let start: Double; public let end: Double         // fractions of the whole, 0...1
    public let kind: Kind; public let hue: Double            // 0..<1, from the middle of the span
}
public struct MapLayout: Sendable {
    public let blocks: [MapBlock]
    public init(source: some MapSource, root: UInt32, fill: Double = 1, maxDepth: Int = 12, minFraction: Double = 0.004)
}
public struct SunburstGeometry: Sendable {
    public enum Hit: Equatable, Sendable { case centre, block(MapBlock), none }
    public init(size: CGSize, fullRings: Int = 5)
    public let centre: CGPoint; public let holeRadius: CGFloat
    public func radii(depth: Int) -> (inner: CGFloat, outer: CGFloat)
    public func path(for block: MapBlock) -> CGPath
    public func hit(_ point: CGPoint, in layout: MapLayout) -> Hit
}
public struct BarsGeometry: Sendable {                       // root at the bottom, depth grows upward
    public init(size: CGSize, rowHeight: CGFloat = 30)
    public func rect(for block: MapBlock) -> CGRect
    public func hit(_ point: CGPoint, in layout: MapLayout) -> MapBlock?
    public func contentHeight(for layout: MapLayout) -> CGFloat
}
```

`fill` is used divided by total capacity, so free space shows as an open gap in the ring. Children below `minFraction`, and bytes no child accounts for, merge into one `.smaller` block at the end of the parent's span.

- [ ] Write failing tests: children stay inside the parent's span and never overlap; spans are proportional; small children and loose bytes merge; `fill` 0.75 ends at 0.75; empty, zero-byte and single-child roots; deep rings are thinner than full rings and all fit in the view; for every block, the middle of its shape hits that block, for sunburst and bars; the centre hits `.centre`; the free gap hits `.none`.
- [ ] Implement. Tests pass. A 100,000-item source lays out in under 50 ms in release mode.

### Task 5: Assistant

**Files:** `Sources/DiskInsight/Assistant/{AssistantModels,PromptBuilder,CLILocator,CLIProcess,StreamParsers,AssistantClient}.swift`; `Tests/DiskInsightTests/{PromptTests,LocatorTests,ParserTests,ClientTests}.swift` plus fake CLI scripts written by the tests

**Produces:**

```swift
public enum Provider: String, CaseIterable, Sendable { case claude, codex; public var label: String { get } }
public struct FolderFacts: Sendable {
    public init(path: String, isFolder: Bool, bytes: UInt64, files: Int, folders: Int, modified: Date?,
                verdict: String?, reason: String?, children: [(name: String, bytes: UInt64)])
}
public struct Exchange: Sendable { public init(question: String, answer: String) }
public enum QuickQuestion: String, CaseIterable, Sendable { case whatIsThis, safeToDelete, whatUsesIt, howToRestore; public var text: String { get } }
public struct PromptBuilder: Sendable {
    public init()
    public func prompt(facts: FolderFacts, history: [Exchange], question: String) -> String
}
public enum AIOpinion: String, Sendable { case safe, checkFirst, keep, unsure
    public static func parse(_ answer: String) -> AIOpinion? }   // reads the first line only
public enum AnswerEvent: Sendable, Equatable { case text(String), finished }
public enum AssistantError: Error, LocalizedError, Equatable {
    case notInstalled(Provider), signedOut(Provider), usageLimit(Provider), timedOut, failed(String)
}
public struct AssistantClient: Sendable {
    public init(overrides: [Provider: String] = [:], idleTimeout: Duration = .seconds(180))
    public func locate(_ provider: Provider) -> URL?
    public func ask(_ provider: Provider, prompt: String, lookInside: URL?) -> AsyncThrowingStream<AnswerEvent, Error>
}
```

- Prompt: up to 20 children. Facts go in a JSON block described as untrusted data. The first answer line must be exactly `Verdict: Safe`, `Verdict: Check first`, `Verdict: Keep` or `Verdict: Unsure`. Ask for a short plain-language answer that admits uncertainty and never claims to have deleted anything.
- Claude arguments: `-p --safe-mode --restricted --strict-mcp-config --tools "" --no-session-persistence --output-format stream-json --include-partial-messages --verbose`. With `lookInside`, tools become `Read,Glob,Grep`, also passed to `--allowedTools`, plus `--add-dir <folder>`. `--tools ""` is a real empty argument.
- Codex arguments: `exec --json --sandbox read-only --skip-git-repo-check -`. `lookInside` is ignored for Codex.
- Prompt goes on standard input. Working folder is a new empty temporary folder, removed afterwards. Environment drops `CLAUDECODE` and `CLAUDE_CODE_*`.
- Search `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/.npm-global/bin`, `~/.bun/bin`, then `PATH`. The child's `PATH` includes these and the CLI's own folder.

- [ ] Write failing tests with fake CLIs: exact argument list; prompt arrives on stdin; Claude deltas are streamed once and not repeated from the final message; Codex `item.completed` agent messages parse; malformed and unknown lines are ignored; 1 MB of stderr does not deadlock; non-zero exit after partial text; idle timeout; cancelling kills the child process; missing CLI; login and limit messages map to their errors; hostile file names stay inside the JSON.
- [ ] Implement. Tests pass.
- [ ] One real Claude check with invented facts for `/Users/example/Library/Developer/Xcode/DerivedData`. Then one with `lookInside` on a temporary folder: it reads a file there and is refused a file in a sibling temporary folder. Do not run Codex and do not update it.

---

## Task 6: App

**Files:** `project.yml`; `App/{DiskLyzerApp,AppModel,Navigation,EngineAdapter,AskModel,CollectorModel}.swift`; `App/Views/{StartView,BrowserView,SunburstView,BarsView,ItemListView,VerdictBadge,AskPanel,PromptPreview,CollectorBar,ReviewSheet,SettingsView,AboutView}.swift`; `App/Assets.xcassets`; `THIRD_PARTY_NOTICES.md` with Leech's full licence; `README.md`; `AppTests/`

**Consumes:** all interfaces above.

- [ ] `project.yml`: app `DiskLyzer`, bundle ID `local.disklyzer.app`, macOS 15.0, ad hoc signing, no sandbox, local packages, dark appearance.
- [ ] Test first: navigation (enter, up, back, forward, breadcrumb, and recovery when the current node is removed), `EngineAdapter` conformance to `MapSource`, Codex consent gating, and that an AI answer never changes a verdict or the collector.
- [ ] Build every screen in the spec. Match its layout: map left, list and Ask panel right, breadcrumb on top, collector at the bottom.
  - Background near `#2B2C31`. Vivid hues by angle, lighter with depth. Files `#7A7A7A`, smaller objects `#3E3F44`. Light system font, thin dark separators.
  - Draw the map with one `Canvas`; recompute the layout only when the node, snapshot or size changes, and off the main thread.
  - Native controls, no tinted card or pill clutter.
- [ ] Volume scans show free space, free plus purgeable, and hidden space (used minus scanned, never negative). Hidden space is a list row, not a map node.
- [ ] Collecting is disabled until the scan completes. Review lists path, size and verdict, warns "Not recognised" for items without a verdict, then offers Move to Trash (default) and Delete Permanently. Trash asks for confirmation with count and size and states that space returns after the Trash is emptied. Results list failures.
- [ ] Delete Permanently opens a separate destructive confirmation: "This cannot be undone", count, size, and how many items are "Check first" or "Not recognised". Cancel is the default button and Return never confirms. The method is not remembered. A partial failure triggers a rescan prompt because sizes are out of date.
- [ ] Codex consent text: "Codex cannot change your files, but it can read files anywhere on this Mac and send them to OpenAI." Ask once, stored in settings, resettable there.
- [ ] Support `--scan <path>` as a launch argument for testing. Reveal, Open in Terminal and Copy Path use `NSWorkspace` and `NSPasteboard`, never a shell.
- [ ] `xcodebuild` succeeds without warnings from project code. Launch with a temporary fixture tree and check each screen from screenshots.

## Task 7: Verification

- [ ] Both package suites and app tests pass; coverage is 80% or more per package.
- [ ] Scan the home folder read-only and compare the top folders with `du`. Record time and memory.
- [ ] One review covering quality, security and the deletion path. Fix critical and high findings.
- [ ] Hand over: how to open the app, Full Disk Access steps, the Codex update command, and anything unverified.
