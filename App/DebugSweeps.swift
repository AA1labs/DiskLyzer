#if DEBUG
import DiskEngine
import Foundation

/// Leftovers, Old Installers and Empty Trash over the made-up home folder given with `--sweep-home`.
/// Without it nothing is opened, so nothing real is read, moved or deleted.
@MainActor enum DebugSweeps {
    static func show(_ state: String, in model: AppModel) async {
        guard let home = LaunchOptions.value("--sweep-home"), home.contains("disklyzer-shots") else { return }
        model.chat.isOpen = false
        if state.hasPrefix("trash") { return await trash(state, home: home, in: model) }
        let kind: SweepModel.Kind = state.hasPrefix("left") ? .leftovers : .installers
        // A made-up home with nothing in it, or with a Downloads folder that cannot be read.
        let other = state.hasSuffix("empty") ? "/Empty" : state.hasSuffix("unreadable") ? "/Locked" : ""
        let list = services(kind, home: home, root: home + other, searching: state.hasSuffix("searching"))
        if kind == .leftovers { model.leftovers = list } else { model.installers = list }
        model.showSweep(kind)
        if state.hasSuffix("searching") {
            try? await Task.sleep(for: .seconds(2))
            return
        }
        await list.task?.value
        await arrange(state, list, in: model)
    }

    private static func arrange(_ state: String, _ list: SweepModel, in model: AppModel) async {
        let first = list.kind == .leftovers ? list.groups.first?.items.first : list.rows.first
        switch String(state.drop { $0 != "-" }) {
        case "-open": list.expanded = first?.path
        case "-shared": list.expanded = list.groups.first { $0.shared != nil }?.items.first?.path
        case "-ticked": first.map { list.toggle($0.path) }
        case "-all": list.toggleAll()
        case "-moving":
            list.toggleAll()
            list.showSampleMoving()
        case "-moved":
            if list.kind == .leftovers, let group = list.groups.first {
                list.toggle(group)
            } else if let first {
                list.toggle(first.path)
            }
            await list.moveToTrash()
        case "-chat":
            model.askSweep(about: nil)
            model.ask.showSample(for: model.sweepNode, question: "Which of these are safest to remove?",
                                 answer: "Sample answer. No CLI was run.\n\nThe caches are the easiest to replace.")
        default: break
        }
    }

    private static func trash(_ state: String, home: String, in model: AppModel) async {
        model.trash.use(TrashEmptier(folder: home + "/.Trash"))
        model.quick = QuickCleanModel(home: home, running: { [] }, installed: { [] },
                                      freeSpace: { _ in 21_000_000_000 }, openTrash: { _ in }, announce: { _ in })
        model.showQuickClean()
        await model.quick.task?.value
        guard state != "trash-row" else { return }
        await model.trash.ask()
        switch state {
        case "trash-progress":
            model.trash.showSampleProgress(TrashProgress(done: 4, total: 9, freedBytes: 2_100_000))
        case "trash-result": await model.trash.confirm()
        default: break
        }
    }

    private static func services(_ kind: SweepModel.Kind, home: String, root: String,
                                 searching: Bool) -> SweepModel {
        let cleaner = Cleaner(trash: { url in
            guard url.path.hasPrefix(home + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = URL(fileURLWithPath: "\(home)/.Trash/\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
        let roots = AppRoots(applicationFolders: [home + "/Applications"], userLibrary: root + "/Library",
                             systemLibrary: home + "/SystemLibrary")
        let real: any Sweeper = kind == .leftovers
            ? LeftoverFinder(sources: LeftoverSources(roots: roots, registry: NoRegistry(), running: { [] },
                                                      volumes: { [] }, pluginFolders: []), cleaner: cleaner)
            : InstallerFinder(
                home: root,
                installed: { (try? await AppDiscovery(roots: roots).installedApps(measureSizes: false).apps) ?? [] },
                mounted: { [home + "/Downloads/Mounted Tool.dmg"] }, cleaner: cleaner)
        return SweepModel(kind: kind, sweeper: searching ? Unfinished(real: real) : real, home: root)
    }
}

private struct NoRegistry: AppRegistry {
    func paths(for identifier: String) -> [String] { [] }
    func indexedApps() -> [RegisteredApp]? { [] }
}

/// A search that stops short of its end and never finishes.
private struct Unfinished: Sweeper {
    let real: any Sweeper

    func find() -> AsyncStream<SweepEvent> {
        AsyncStream { continuation in
            Task {
                var found = 0
                for await event in real.find() {
                    if case .found = event { found += 1 }
                    continuation.yield(event)
                    if found == 2 { return }
                }
            }
        }
    }
    func remove(_ items: [FoundItem]) async -> UninstallReport { await real.remove(items) }
    func restore(_ report: UninstallReport) async -> [SkippedRemoval] { await real.restore(report) }
}
#endif
