import AppKit
import DiskEngine
import Foundation
import Observation
import SwiftUI

/// Caches that can go without a full scan. Deleting is permanent and only follows a confirmation.
@Observable @MainActor final class QuickCleanModel {
    enum TrashSize: Equatable { case looking, known(UInt64), unknown }
    typealias Find = @Sendable (QuickCleanQuery, [InstalledApp]) -> AsyncStream<QuickCleanEvent>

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

    /// Every row, in the order they were first found.
    private(set) var found: [QuickCleanRow] = []
    private(set) var skipped: [(path: String, reason: String)] = []
    private(set) var leftOut = (count: 0, bytes: UInt64(0))
    /// Whether sandboxed apps were left out of the last search.
    private(set) var lacksFullDiskAccess = false
    var showsLocked = false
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
    /// The bundle identifiers and names of the apps that are running.
    private var openNow: Set<String> = []
    private var openNames: Set<String> = []
    /// Tool rows the user unticked, and rows to check first that the user ticked. Neither is saved.
    private var unticked: Set<String> = []
    private var tickedChecks: Set<String> = []

    let home: String
    private let running: @MainActor () -> [RunningProcess]
    private let appName: @MainActor (String) -> String
    private let installed: @Sendable () async -> [InstalledApp]
    private let freeSpace: @Sendable (String) -> UInt64?
    private let openFolder: @MainActor (URL) -> Void
    private let announce: @MainActor (String) -> Void
    private let findEvents: Find
    private let fullDiskAccess: @MainActor () -> Bool
    /// The home folder with links resolved, as the search writes paths.
    private let realHome: String

    init(home: String = NSHomeDirectory(),
         running: @escaping @MainActor () -> [RunningProcess] = { systemRunningProcesses() },
         appName: @escaping @MainActor (String) -> String = QuickCleanModel.systemName,
         installed: @escaping @Sendable () async -> [InstalledApp] = QuickCleanModel.installedApps,
         freeSpace: @escaping @Sendable (String) -> UInt64? = QuickClean.volumeFreeSpace,
         openTrash: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() },
         fullDiskAccess: @escaping @MainActor () -> Bool = { SystemActions.hasFullDiskAccess },
         find: Find? = nil) {
        self.announce = announce
        self.fullDiskAccess = fullDiskAccess
        findEvents = find ?? { query, apps in
            QuickClean(runningBundleIDs: query.running, home: home, apps: apps, runningNames: query.names,
                       includesContainers: query.includesContainers).find()
        }
        realHome = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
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
        found = found.compactMap { $0.keeping { FileCheck.exists($0.item.path) } }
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
        found = []
        skipped = []
        leftOut = (0, 0)
        trash = .looking
        tickedChecks = []
        confirmation = nil
        checkedAt = nil
        isFinding = true
        (search, summary, wasStopped, foundBytes) = (nil, nil, false, 0)
        (expanded, subject, looksInside) = (nil, nil, false)
        chatKeys = [:]
        started = .now
        announce("Looking for caches")
        refreshRunning()
        let access = fullDiskAccess()
        lacksFullDiskAccess = !access
        let query = QuickCleanQuery(running: openNow, names: openNames, includesContainers: access)
        task = Task { [weak self, findEvents, installed] in
            let apps = await installed()
            if Task.isCancelled { return }
            for await event in findEvents(query, apps) {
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
            if item.lock == nil { foundBytes += item.bytes }
            let id = QuickCleanRow.id(for: item)
            if let index = found.firstIndex(where: { $0.id == id }) {
                found[index].add(item)
            } else {
                found.append(QuickCleanRow(item, home: realHome))
            }
        case .skipped(let path, let why):
            skipped.append(((path as NSString).abbreviatingWithTildeInPath, why.text))
        case .smallLeftOut(let count, let bytes):
            leftOut = (count, bytes)
        case .trash(let bytes):
            trash = bytes.map(TrashSize.known) ?? .unknown
            trashLook = TrashLook(bytes: bytes)
        }
    }

    // MARK: Sections

    /// The rows of one section that can be removed. All but the fixed places are largest first.
    func rows(_ kind: QuickCleanKind) -> [QuickCleanRow] {
        let section = found.filter { $0.kind == kind && $0.lock == nil }
        return kind == .tool ? section : section.sorted(by: Self.larger)
    }

    var safeRows: [QuickCleanRow] { rows(.tool) }
    /// Everything to check first.
    var cacheRows: [QuickCleanRow] { QuickCleanKind.sections.dropFirst().flatMap(rows) }
    /// Listed only. macOS looks after them.
    var lockedRows: [QuickCleanRow] { found.filter { $0.lock != nil }.sorted(by: Self.larger) }

    private static func larger(_ one: QuickCleanRow, _ other: QuickCleanRow) -> Bool {
        (one.bytes, other.name) > (other.bytes, one.name)
    }

    // MARK: Ticking

    func refreshRunning() {
        let processes = running()
        let ids = Set(processes.compactMap(\.bundleIdentifier))
        let names = Set(processes.flatMap(\.names))
        if ids != openNow { openNow = ids }
        if names != openNames { openNames = names }
    }

    /// Why the row cannot be ticked now.
    func blockedNote(_ row: QuickCleanRow) -> String? {
        let inUse = row.uses.lazy.compactMap { item in
            (item.runningApp ?? item.openApp(among: self.openNow, named: self.openNames)).map { (item, $0) }
        }
        guard let (item, open) = inUse.first else { return nil }
        if item.isCheckFirst { return "Quit \(DisplayText.escaped(item.appName ?? appName(open))) first" }
        return "\(DisplayText.escaped(appName(open))) is open"
    }

    func isTicked(_ row: QuickCleanRow) -> Bool {
        guard row.lock == nil, blockedNote(row) == nil else { return false }
        return row.kind == .tool ? !unticked.contains(row.id) : tickedChecks.contains(row.id)
    }

    func toggle(_ row: QuickCleanRow) {
        guard row.lock == nil, blockedNote(row) == nil, !isRemoving else { return }
        if row.kind == .tool {
            unticked.formSymmetricDifference([row.id])
        } else {
            tickedChecks.formSymmetricDifference([row.id])
        }
    }

    /// The rows of one section that can be ticked now.
    func selectable(_ kind: QuickCleanKind) -> [QuickCleanRow] {
        rows(kind).filter { blockedNote($0) == nil }
    }

    func tickState(_ kind: QuickCleanKind) -> TickState {
        let rows = selectable(kind)
        return TickState(ticked: rows.filter(isTicked).count, of: rows.count)
    }

    /// Ticks all of one section, or unticks them if all are ticked. Rows in use stay as they are.
    func toggleAll(_ kind: QuickCleanKind) {
        guard !isRemoving, !isFinding else { return }
        let ticks = tickState(kind) != .all
        for row in selectable(kind) where isTicked(row) != ticks { toggle(row) }
    }

    var selected: [QuickCleanRow] { (safeRows + cacheRows).filter(isTicked) }
    var selectedBytes: UInt64 { selected.reduce(0) { $0 + $1.bytes } }

    var headline: String {
        selected.isEmpty ? "Nothing is ticked" : "You can free \(Format.bytes(selectedBytes))"
    }

    /// What could go but is not ticked. Nil when that is nothing.
    var moreLine: String? {
        let all = (safeRows + cacheRows).reduce(0) { $0 + $1.bytes }
        let more = all - selectedBytes
        return more == 0 ? nil : "\(Format.bytes(more)) more needs a look or an open app closed"
    }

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
            safe: chosen.filter { $0.kind == .tool }, caches: chosen.filter { $0.kind != .tool })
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
        var rowOf: [String: Int] = [:]
        for (index, row) in ready.enumerated() {
            for item in row.items { rowOf[item.item.path] = index }
        }
        let places = rowOf
        let result = await QuickClean(runningBundleIDs: openNow, home: home, runningNames: openNames)
            .delete(ready.flatMap(\.items), freeSpace: freeSpace) { [weak self] _, item in
                guard let index = places[item.item.path], let self else { return false }
                if let late = await self.begin(ready[index], number: index + 1, of: ready.count) {
                    await MainActor.run {
                        if !kept.contains(where: { $0.id == late.id }) { kept.append(late) }
                    }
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
        let gone = Set(result.results.filter { $0.error == nil }.map(\.item.path))
        let errors = Dictionary(result.results.compactMap { one in one.error.map { (one.item.path, $0) } },
                                uniquingKeysWith: { first, _ in first })
        let held = Set(kept.map(\.id))
        // Each row is named once, with its first reason.
        let failed = asked.rows.filter { !held.contains($0.id) }.compactMap { row -> QuickCleanOutcome.Failure? in
            let reasons = row.items.compactMap { errors[$0.item.path] }
            guard let first = reasons.first else { return nil }
            let count = reasons.count > 1 ? " (\(Format.count(reasons.count, row.kind.itemNoun)))" : ""
            return QuickCleanOutcome.Failure(id: row.id, name: row.name, reason: first + count)
        }
        found = found.compactMap { $0.keeping { !gone.contains($0.item.path) } }
        if !gone.isEmpty || result.results.contains(where: \.isPartial) { removedAt = .now }
        let freed = result.freedBytes.map { "Freed \(Format.bytes($0))" } ?? "Freed: size unknown"
        outcome = QuickCleanOutcome(title: gone.isEmpty ? "Nothing was removed" : freed, removed: gone.count,
                                    failures: kept + failed)
    }
}
