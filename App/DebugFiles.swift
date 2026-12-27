#if DEBUG
import DiskEngine
import DiskInsight
import Foundation

/// The file lists over the folder given with `--scan`, and Quick Clean over the made-up home folder
/// given with `--quick-home`. Without it Quick Clean is not opened, so nothing real is read or deleted.
@MainActor enum DebugFiles {
    static func show(_ state: String, in model: AppModel) async {
        model.chat.isOpen = false
        if state.hasPrefix("files") {
            await files(state, in: model)
        } else if state.hasPrefix("dup") {
            await duplicates(state, in: model)
        } else if let home = LaunchOptions.value("--quick-home"), home.contains("disklyzer-shots") {
            await quick(state, home: home, in: model)
        }
    }

    private static func files(_ state: String, in model: AppModel) async {
        model.viewMode = .largeFiles
        await model.files.task?.value
        let inPackage = model.files.visible.first { $0.packagePath != nil }
        if state == "files-package" { model.selection = inPackage?.id }
    }

    private static func duplicates(_ state: String, in model: AppModel) async {
        if state == "dup-during" { model.duplicates = DuplicatesModel(find: unfinished) }
        model.viewMode = .duplicates
        guard state != "dup-before" else { return }
        model.findDuplicates()
        if state == "dup-during" {
            try? await Task.sleep(for: .seconds(1))
            return
        }
        await model.duplicates.task?.value
        if state == "dup-moving" {
            model.duplicates.moving = TrashMove(items: 14, bytes: 3_400_000_000, done: 3, steps: 8)
        }
        if state == "dup-ticked", let row = model.duplicates.rows.first { model.keep(newest: true, in: row) }
    }

    /// A search that never ends.
    private static let unfinished: DuplicatesModel.Find = { snapshot, scope in
        AsyncStream { continuation in
            Task {
                for await event in DuplicateFinder().find(in: snapshot, scope: scope) {
                    if case .finished = event { return }
                    continuation.yield(event)
                }
            }
        }
    }

    private static func quick(_ state: String, home: String, in model: AppModel) async {
        model.quick = services(home: home, searching: state == "quick-searching")
        model.showQuickClean()
        if state == "quick-searching" {
            try? await Task.sleep(for: .seconds(2))
            return
        }
        await model.quick.task?.value
        let rows = model.quick.safeRows + model.quick.cacheRows
        switch state {
        case "quick-expanded": model.quick.expanded = model.quick.safeRows.first?.id
        case "quick-confirm": model.quick.askToDelete()
        case "quick-confirm-cache":
            if let row = model.quick.cacheRows.first(where: { model.quick.blockedNote($0) == nil }) {
                model.quick.toggle(row)
            }
            model.quick.askToDelete()
        case "quick-all":
            for kind in QuickCleanKind.sections.dropFirst() { model.quick.toggleAll(kind) }
        case "quick-locked": model.quick.showsLocked = true
        case "quick-confirm-unknown":
            if let row = model.quick.cacheRows.first(where: { !$0.isIdentified }) { model.quick.toggle(row) }
            if let row = model.quick.rows(.webCache).first { model.quick.toggle(row) }
            if let row = model.quick.rows(.log).first { model.quick.toggle(row) }
            model.quick.askToDelete()
        case "quick-some":
            if let row = model.quick.selectable(.tool).first { model.quick.toggle(row) }
            if let row = model.quick.selectable(.appCache).first { model.quick.toggle(row) }
        case "quick-removing": model.quick.showSampleRemoving()
        case "quick-result":
            model.quick.askToDelete()
            await model.quick.confirm()
        case "quick-chat-all": chat(about: nil, in: model)
        case "quick-chat-one":
            model.quick.expanded = rows.first?.id
            chat(about: rows.first, in: model)
        default: break
        }
    }

    private static func chat(about row: QuickCleanRow?, in model: AppModel) {
        model.askQuick(about: row)
        model.ask.showSample(
            for: model.quickNode, question: row == nil ? "Which of these are safest to remove?" : "What is this?",
            answer: row == nil
                ? "Sample answer. No CLI was run.\n\nThe package caches are the easiest to replace.\n\n"
                    + "- **npm cache** needs a network connection next time.\n- Build data means one slower build."
                : "Sample answer. No CLI was run.\n\nThis is build output. Your source files are not in it.")
    }

    private static func services(home: String, searching: Bool) -> QuickCleanModel {
        let roots = AppRoots(applicationFolders: [home + "/Applications"], userLibrary: home + "/Library",
                             systemLibrary: home + "/SystemLibrary")
        let readings = FreeReadings()
        let find: QuickCleanModel.Find? = searching ? { @Sendable query, apps in
            part(of: QuickClean(runningBundleIDs: query.running, home: home, apps: apps).find())
        } : nil
        return QuickCleanModel(
            home: home,
            running: { [RunningProcess(bundleIdentifier: "com.apple.dt.Xcode", path: nil),
                        RunningProcess(bundleIdentifier: "com.example.chatter", path: nil)] },
            appName: { $0 == "com.apple.dt.Xcode" ? "Xcode" : "Chatter" },
            installed: { (try? await AppDiscovery(roots: roots).installedApps(measureSizes: false).apps) ?? [] },
            freeSpace: { _ in readings.next() }, openTrash: { _ in }, announce: { _ in },
            fullDiskAccess: { LaunchOptions.value("--no-access") == nil }, find: find)
    }

    /// The first places of a search, which then waits.
    nonisolated private static func part(of events: AsyncStream<QuickCleanEvent>) -> AsyncStream<QuickCleanEvent> {
        AsyncStream { continuation in
            Task {
                for await event in events {
                    continuation.yield(event)
                    if case .progress(let now) = event, now.done == 17 { return }
                }
            }
        }
    }
}

/// Made-up free space: 21 GB, then 15.8 GB more.
private final class FreeReadings: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UInt64] = [21_000_000_000, 36_800_000_000]

    func next() -> UInt64? {
        lock.withLock { values.count > 1 ? values.removeFirst() : values.first }
    }
}
#endif
