import AppKit
import DiskEngine
import Foundation
import Observation
import SwiftUI

struct QuickCleanRow: Identifiable, Sendable {
    let item: QuickCleanItem
    let name: String
    let guide: QuickCleanGuide
    /// Where it is, below the home folder.
    let location: String
    var id: String { item.item.path }
}

/// What is about to be deleted for good, as the user is asked about it.
struct QuickCleanConfirmation {
    let safe: [QuickCleanRow]
    let caches: [QuickCleanRow]
    var rows: [QuickCleanRow] { safe + caches }
    var bytes: UInt64 { rows.reduce(0) { $0 + $1.item.bytes } }
}

struct QuickCleanOutcome {
    struct Failure: Identifiable {
        let id: String
        let name: String
        let reason: String
    }

    let title: String
    let removed: Int
    let failures: [Failure]
}

/// Caches that can go without a full scan. Deleting is permanent and only follows a confirmation.
@Observable @MainActor final class QuickCleanModel {
    enum TrashSize: Equatable { case looking, known(UInt64), unknown }
    typealias Find = @Sendable (Set<String>, [InstalledApp]) -> AsyncStream<QuickCleanEvent>

    /// The item being deleted.
    struct Removing {
        let number, total: Int
        let name: String
        var text: String { "Removing \(number) of \(total): \(DisplayText.escaped(name))" }
    }

    /// Chat keys from here up are not nodes of a scan.
    static let firstChatKey = NodeID.max - 1_000_000

    private(set) var search: QuickCleanProgress?
    private(set) var foundBytes: UInt64 = 0
    private(set) var wasStopped = false
    /// What the search came to, once it has ended.
    private(set) var summary: String?
    private(set) var removing: Removing?
    /// The row that shows its details.
    var expanded: String?
    var chatOpen = false
    /// The row the chat is about. Nil for all of them.
    var subject: String?
    var looksInside = false
    /// Chat keys by row, for this search. "" is the whole list.
    @ObservationIgnored private var chatKeys: [String: NodeID] = [:]
    @ObservationIgnored private var nextChatKey = QuickCleanModel.firstChatKey
    @ObservationIgnored private var started = ContinuousClock.now

    private(set) var safeRows: [QuickCleanRow] = []
    private(set) var cacheRows: [QuickCleanRow] = []
    private(set) var skipped: [(path: String, reason: String)] = []
    private(set) var leftOut = (unidentified: 0, small: 0)
    private(set) var trash = TrashSize.looking
    /// Kept when a new search starts, for the start screen.
    private(set) var trashLook: TrashLook?
    private(set) var isFinding = false
    private(set) var isRemoving = false
    /// When the last search ran to its end. Nil before that.
    private(set) var checkedAt: CheckTime?
    private(set) var confirmation: QuickCleanConfirmation?
    private(set) var outcome: QuickCleanOutcome?
    /// When something was last deleted, to tell that a scan is out of date.
    private(set) var removedAt: Date?
    private(set) var task: Task<Void, Never>?
    /// The bundle identifiers of the apps that are running.
    private var openNow: Set<String> = []
    /// Safe rows the user unticked, and app caches the user ticked. Neither is saved.
    private var unticked: Set<String> = []
    private var tickedCaches: Set<String> = []

    let home: String
    private let running: @MainActor () -> [RunningProcess]
    private let appName: @MainActor (String) -> String
    private let installed: @Sendable () async -> [InstalledApp]
    private let freeSpace: @Sendable (String) -> UInt64?
    private let openFolder: @MainActor (URL) -> Void
    private let announce: @MainActor (String) -> Void
    private let findEvents: Find

    init(home: String = NSHomeDirectory(),
         running: @escaping @MainActor () -> [RunningProcess] = { systemRunningProcesses() },
         appName: @escaping @MainActor (String) -> String = QuickCleanModel.systemName,
         installed: @escaping @Sendable () async -> [InstalledApp] = QuickCleanModel.installedApps,
         freeSpace: @escaping @Sendable (String) -> UInt64? = QuickClean.volumeFreeSpace,
         openTrash: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() },
         find: Find? = nil) {
        self.announce = announce
        findEvents = find ?? { QuickClean(runningBundleIDs: $0, home: home, apps: $1).find() }
        self.home = home
        self.running = running
        self.appName = appName
        self.installed = installed
        self.freeSpace = freeSpace
        openFolder = openTrash
    }

    @Sendable static func installedApps() async -> [InstalledApp] {
        (try? await AppDiscovery().installedApps(measureSizes: false).apps) ?? []
    }

    static func systemName(_ id: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return ["com.apple.dt.Xcode": "Xcode", "com.apple.iphonesimulator": "Simulator"][id] ?? id
    }

    // MARK: Finding

    /// Shows what was found earlier in this session, without searching again.
    func open(trashIsStale: Bool = false) {
        guard !isRemoving else { return }
        outcome = nil
        guard checkedAt != nil else {
            unticked = []
            return find()
        }
        safeRows.removeAll { !FileCheck.exists($0.id) }
        cacheRows.removeAll { !FileCheck.exists($0.id) }
        if trashIsStale { trash = .unknown }
        subject = nil
        refreshRunning()
    }

    func checkAgain() {
        if !isRemoving { find() }
    }

    func close() {
        task?.cancel()
        isFinding = false
        confirmation = nil
    }

    /// Keeps what was found.
    func stop() {
        guard isFinding else { return }
        task?.cancel()
        isFinding = false
        wasStopped = true
        summary = "Stopped. The list is incomplete."
        announce(summary ?? "")
    }

    func chatKey(for row: String?) -> NodeID {
        if let known = chatKeys[row ?? ""] { return known }
        chatKeys[row ?? ""] = nextChatKey
        nextChatKey += 1
        return nextChatKey - 1
    }

    private func find() {
        task?.cancel()
        safeRows = []
        cacheRows = []
        skipped = []
        leftOut = (0, 0)
        trash = .looking
        tickedCaches = []
        confirmation = nil
        checkedAt = nil
        isFinding = true
        (search, summary, wasStopped, foundBytes) = (nil, nil, false, 0)
        (expanded, subject, looksInside) = (nil, nil, false)
        chatKeys = [:]
        started = .now
        announce("Looking for caches")
        refreshRunning()
        task = Task { [weak self, findEvents, installed, openNow] in
            let apps = await installed()
            if Task.isCancelled { return }
            for await event in findEvents(openNow, apps) {
                if Task.isCancelled { return }
                self?.receive(event)
            }
            if !Task.isCancelled { self?.end() }
        }
    }

    private func end() {
        isFinding = false
        checkedAt = CheckTime()
        let seconds = Int(((ContinuousClock.now - started) / .seconds(1)).rounded())
        let skips = skipped.isEmpty ? "" : ", \(skipped.count) skipped"
        summary = "Checked \(Format.count(search?.total ?? 0, "place")) in \(seconds) s\(skips)"
        announce(summary ?? "")
    }

    private func receive(_ event: QuickCleanEvent) {
        switch event {
        case .progress(let now):
            search = now
        case .found(let item):
            let known = item.location.flatMap { QuickCleanGuide.safe[$0] }
            let name = known?.title ?? item.appName ?? item.folderName
            let row = QuickCleanRow(item: item, name: name, guide: known ?? .appCache(DisplayText.escaped(name)),
                                    location: below(home: item.item.path))
            foundBytes += item.bytes
            if item.isAppCache { cacheRows.append(row) } else { safeRows.append(row) }
        case .skipped(let path, let why):
            skipped.append(((path as NSString).abbreviatingWithTildeInPath, why.text))
        case .appCachesLeftOut(let unidentified, let small):
            leftOut = (unidentified, small)
        case .trash(let bytes):
            trash = bytes.map(TrashSize.known) ?? .unknown
            trashLook = TrashLook(bytes: bytes)
        }
    }

    /// The path as written from the home folder.
    private func below(home path: String) -> String {
        let real = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        return path.hasPrefix(real + "/") ? "~" + path.dropFirst(real.count) : path
    }

    // MARK: Ticking

    func refreshRunning() {
        let now = Set(running().compactMap(\.bundleIdentifier))
        if now != openNow { openNow = now }
    }

    /// Why the row cannot be ticked now.
    func blockedNote(_ row: QuickCleanRow) -> String? {
        guard let open = row.item.runningApp ?? row.item.openApp(among: openNow) else { return nil }
        if row.item.isAppCache { return "Quit \(DisplayText.escaped(row.item.appName ?? appName(open))) first" }
        return "\(DisplayText.escaped(appName(open))) is open"
    }

    func isTicked(_ row: QuickCleanRow) -> Bool {
        guard blockedNote(row) == nil else { return false }
        return row.item.isAppCache ? tickedCaches.contains(row.id) : !unticked.contains(row.id)
    }

    func toggle(_ row: QuickCleanRow) {
        guard blockedNote(row) == nil, !isRemoving else { return }
        if row.item.isAppCache {
            tickedCaches.formSymmetricDifference([row.id])
        } else {
            unticked.formSymmetricDifference([row.id])
        }
    }

    /// The rows of one section that can be ticked now.
    func selectable(appCaches: Bool) -> [QuickCleanRow] {
        (appCaches ? cacheRows : safeRows).filter { blockedNote($0) == nil }
    }

    func tickState(appCaches: Bool) -> TickState {
        let rows = selectable(appCaches: appCaches)
        return TickState(ticked: rows.filter(isTicked).count, of: rows.count)
    }

    /// Ticks all of one section, or unticks them if all are ticked. Locked rows stay as they are.
    func toggleAll(appCaches: Bool) {
        guard !isRemoving, !isFinding else { return }
        let ticks = tickState(appCaches: appCaches) != .all
        for row in selectable(appCaches: appCaches) where isTicked(row) != ticks { toggle(row) }
    }

    var selected: [QuickCleanRow] { (safeRows + cacheRows).filter(isTicked) }
    var selectedBytes: UInt64 { selected.reduce(0) { $0 + $1.item.bytes } }

    /// Free space on the disk that holds the home folder.
    var freeBytes: UInt64? { freeSpace(home) }

    func openTrash() {
        openFolder(URL(fileURLWithPath: home + "/.Trash", isDirectory: true))
    }

    /// After the Trash was emptied.
    func trashNowHolds(_ bytes: UInt64?) {
        trash = bytes.map(TrashSize.known) ?? .unknown
        trashLook = TrashLook(bytes: bytes)
    }

    // MARK: Deleting

    /// Asks first. Nothing is removed here.
    func askToDelete() {
        refreshRunning()
        let chosen = selected
        guard !isRemoving, !isFinding, !chosen.isEmpty else { return }
        confirmation = QuickCleanConfirmation(
            safe: chosen.filter { !$0.item.isAppCache }, caches: chosen.filter { $0.item.isAppCache })
    }

    func cancel() { confirmation = nil }

    /// Deletes what was confirmed, one after another, leaving out what has come into use since.
    func confirm() async {
        guard let asked = confirmation, !isRemoving else { return }
        confirmation = nil
        isRemoving = true
        refreshRunning()
        var kept = asked.rows.compactMap(leftOut)
        let ready = asked.rows.filter { blockedNote($0) == nil }
        announce("Removing \(Format.count(ready.count, "item"))")
        let result = await QuickClean(runningBundleIDs: openNow, home: home)
            .delete(ready.map(\.item), freeSpace: freeSpace) { [weak self] index, item in
                guard let row = ready.first(where: { $0.id == item.item.path }) else { return false }
                guard let self else { return false }
                if let late = await self.begin(row, number: index + 1, of: ready.count) {
                    await MainActor.run { kept.append(late) }
                    return false
                }
                return true
            }
        finish(result, asked: asked, kept: kept)
        removing = nil
        isRemoving = false
        announce(outcome?.title ?? "")
    }

    private func leftOut(_ row: QuickCleanRow) -> QuickCleanOutcome.Failure? {
        blockedNote(row).map { QuickCleanOutcome.Failure(id: row.id, name: row.name, reason: "Not removed: \($0)") }
    }

    /// Looks again just before an item goes. Returns why it stays.
    private func begin(_ row: QuickCleanRow, number: Int, of total: Int) -> QuickCleanOutcome.Failure? {
        removing = Removing(number: number, total: total, name: row.name)
        refreshRunning()
        return leftOut(row)
    }

    #if DEBUG
    /// The middle of a removal, for a picture. Nothing is removed.
    func showSampleRemoving() {
        let chosen = selected
        guard chosen.count > 1 else { return }
        isRemoving = true
        removing = Removing(number: 2, total: chosen.count, name: chosen[1].name)
    }
    #endif

    private func finish(_ result: QuickCleanRemoval, asked: QuickCleanConfirmation,
                        kept: [QuickCleanOutcome.Failure]) {
        let names = Dictionary(asked.rows.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let failed = result.results.compactMap { one in
            one.error.map { QuickCleanOutcome.Failure(id: one.item.path,
                                                      name: names[one.item.path] ?? one.item.path, reason: $0) }
        }
        let gone = Set(result.results.filter { $0.error == nil }.map(\.item.path))
        safeRows.removeAll { gone.contains($0.id) }
        cacheRows.removeAll { gone.contains($0.id) }
        if !gone.isEmpty || result.results.contains(where: \.isPartial) { removedAt = .now }
        let freed = result.freedBytes.map { "Freed \(Format.bytes($0))" } ?? "Freed: size unknown"
        outcome = QuickCleanOutcome(title: gone.isEmpty ? "Nothing was removed" : freed, removed: gone.count,
                                    failures: kept + failed)
    }
}

extension QuickCleanSkip {
    var text: String {
        switch self {
        case .link: "It is a link"
        case .cloudOnly: "Its contents are only in iCloud"
        case .otherVolume: "It is on another disk"
        case .protected: "It holds something protected, such as a Git repository"
        case .incomplete: "Parts of it could not be read"
        }
    }
}
