import DiskEngine
import DiskInsight
import Foundation
import Observation

@Observable @MainActor final class AppModel {
    enum Screen { case start, browser, applications }
    enum Tab: String, CaseIterable { case all = "All", problems = "Problems" }
    enum ViewMode: String, CaseIterable { case sunburst = "Sunburst", bars = "Bars" }
    typealias ScanFunction = @Sendable (URL, ScanControl) -> AsyncThrowingStream<ScanUpdate, Error>

    /// The live figures of a running scan.
    struct ScanProgress: Equatable {
        let url: URL
        var bytes: UInt64 = 0
        var items = 0
        var folder: String?

        func updated(by update: ScanUpdate) -> ScanProgress {
            let root = update.snapshot.info(0)
            return ScanProgress(url: url, bytes: root?.bytes ?? 0,
                                items: (root?.fileCount ?? 0) + (root?.folderCount ?? 0),
                                folder: update.currentFolder ?? folder)
        }
    }

    private(set) var screen = Screen.start
    /// The scan's tree without what has since been removed.
    private(set) var snapshot: DiskSnapshot?
    /// The tree as scanned, from which `snapshot` is derived so that removals can be undone.
    private(set) var base: DiskSnapshot?
    /// Nil unless a scan is running. The start screen shows it.
    private(set) var scanning: ScanProgress?
    private(set) var scanError: String?
    /// When the scan that is still open finished.
    private(set) var scannedAt: Date?
    private(set) var volume: VolumeInfo?
    private(set) var volumes: [VolumeInfo] = []
    private(set) var navigation = Navigation()
    private(set) var map = MapData()
    private(set) var scanTask: Task<Void, Never>?
    private(set) var layoutTask: Task<Void, Never>?
    private(set) var askTarget: NodeID?
    /// The item being asked about, as it was, when it has since been removed.
    private(set) var departedTarget: NodeInfo?
    var removal = RemovalLog()
    /// The folder the scan cannot get an answer from, usually because macOS is asking the user.
    private(set) var waitingOn: String?
    private var scanControl = ScanControl()
    private var scanNumber = 0
    var tab = Tab.all {
        didSet { if tab != oldValue { expandedProblem = nil } }
    }
    /// The problem row that shows its details. It follows the selection.
    var expandedProblem: ExpandedProblem?
    /// The item for which "Let it look inside" is ticked.
    var lookInsideTarget: NodeID?
    var viewMode = ViewMode.sunburst
    /// The block id under the pointer, shared by the map and the list.
    var hovered: String?
    /// The list selection, which "Collect Selected" acts on.
    var selection: NodeID? {
        didSet { if selection != oldValue { expandSelection() } }
    }
    /// True while the question field has the keyboard, so Command-Delete edits text.
    var isTyping = false
    var ask: AskModel
    var collector: CollectorModel
    let chat: ChatPane
    var uninstall: UninstallModel
    private var rootURL: URL?
    private let stopQuestions: @Sendable () async -> Void
    private let scanFolder: ScanFunction

    init(ask run: AskFunction? = nil, cleaner: Cleaner = Cleaner(), defaults: UserDefaults = .standard,
         scanFolder: @escaping ScanFunction = { DiskScanner().scan(root: $0, control: $1) },
         uninstall: UninstallModel? = nil) {
        self.scanFolder = scanFolder
        self.uninstall = uninstall ?? UninstallModel()
        let client = AssistantClient()
        ask = AskModel(run: run ?? { client.ask($0, prompt: $1, lookInside: $2) }, defaults: defaults)
        stopQuestions = { await client.waitUntilStopped() }
        collector = CollectorModel(cleaner: cleaner)
        chat = ChatPane(defaults: defaults)
        ask.resolve = { [weak self] items, node in
            self?.base.map { SuggestionList.resolve(items, from: node, in: $0) }
        }
        refreshVolumes()
    }

    var space: VolumeSpace? {
        guard let volume, let total = snapshot?.info(0)?.bytes else { return nil }
        return VolumeSpace(volume: volume, scanned: total)
    }

    var breadcrumb: [NodeInfo] {
        guard let snapshot else { return [] }
        return snapshot.ancestors(of: navigation.current).compactMap { snapshot.info($0) }
    }

    var target: NodeID { askTarget ?? navigation.current }

    func title(of info: NodeInfo) -> String {
        guard info.id == 0 else { return info.name }
        return volume?.name ?? (info.name.isEmpty ? "/" : info.name)
    }

    func refreshVolumes() { volumes = VolumeInfo.mounted() }

    var isComplete: Bool { snapshot != nil }

    /// The disk whose row shows the scan. Nil when a folder is being scanned.
    var scanRow: URL? { scanning.flatMap { disk(at: $0.url) } }

    /// The finished scan that the start screen can open again.
    var finishedScan: URL? { snapshot == nil || scanning != nil ? nil : rootURL }

    /// The disk whose row offers the finished scan. Nil when a folder was scanned.
    var finishedRow: URL? { finishedScan.flatMap(disk) }

    private func disk(at url: URL) -> URL? {
        let path = url.resolvingSymlinksInPath().path
        return volumes.first { $0.url.path == path }?.url
    }

    // MARK: Scanning

    /// Node ids belong to one scan, so the tree stays until a removal is over.
    private var isRemoving: Bool {
        removal.pending > 0 || collector.stage == .removing || uninstall.isRemoving
    }

    func scan(_ url: URL) {
        guard !isRemoving else { return }
        scanTask?.cancel()
        layoutTask?.cancel()
        rootURL = url
        snapshot = nil
        base = nil
        scannedAt = nil
        scanError = nil
        navigation = Navigation()
        map = MapData()
        hovered = nil
        selection = nil
        expandedProblem = nil
        lookInsideTarget = nil
        askTarget = nil
        departedTarget = nil
        removal = RemovalLog(settle: removal.settle)
        waitingOn = nil
        scanControl = ScanControl()
        scanNumber += 1
        ask.reset()
        collector.reset()
        refreshVolumes()
        let path = url.resolvingSymlinksInPath().path
        volume = volumes.first { $0.url.path == path }
        screen = .start
        scanning = ScanProgress(url: url)
        start(url)
    }

    private func start(_ url: URL) {
        let stream = scanFolder(url, scanControl)
        scanTask = Task { [weak self] in
            do {
                for try await update in stream {
                    if Task.isCancelled { return }
                    self?.receive(update)
                }
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func receive(_ update: ScanUpdate) {
        waitingOn = update.waitingOn
        guard update.isComplete else {
            scanning = scanning?.updated(by: update)
            return
        }
        scanning = nil
        base = update.snapshot
        snapshot = update.snapshot
        scannedAt = .now
        screen = .browser
        refreshLayout()
    }

    /// Gives up on folders that do not answer and finishes with what was read.
    func skipWaiting() { scanControl.skipWaiting() }

    /// Stops the scan and throws away what it had read.
    func cancelScan() {
        scanTask?.cancel()
        scanning = nil
        waitingOn = nil
    }

    private func fail(_ error: Error) {
        scanning = nil
        waitingOn = nil
        scanError = error.localizedDescription
    }

    func rescan() {
        if let rootURL, screen == .browser { scan(rootURL) }
    }

    func showStart() {
        guard !isRemoving, scanning == nil else { return }
        ask.cancel()
        refreshVolumes()
        screen = .start
    }

    /// Opens the finished scan where it was left, without scanning again.
    func showResults() {
        guard finishedScan != nil, !isRemoving else { return }
        screen = .browser
    }

    /// The installed apps need no scan, but wait while one is running.
    func showApplications() {
        guard scanning == nil, !isRemoving else { return }
        ask.cancel()
        screen = .applications
        uninstall.open()
    }

    // MARK: Navigation

    func enter(_ id: NodeID) {
        guard snapshot?.info(id)?.kind == .folder else { return }
        move(to: navigation.entering(id))
    }

    func goUp() { move(to: navigation.goingUp(parent: snapshot?.info(navigation.current)?.parent)) }
    func goBack() { move(to: navigation.goingBack()) }
    func goForward() { move(to: navigation.goingForward()) }

    private func move(to next: Navigation) {
        guard next != navigation else { return }
        navigation = next
        expandedProblem = nil
        lookInsideTarget = nil
        askTarget = nil
        departedTarget = nil
        hovered = nil
        selection = nil
        refreshLayout()
    }

    func refreshLayout() {
        layoutTask?.cancel()
        guard let snapshot else { return }
        let node = navigation.current
        let fill = node == 0 ? space?.fill ?? 1 : 1
        layoutTask = Task { [weak self] in
            let data = await Task.detached {
                MapData(snapshot: snapshot, node: node, fill: fill)
            }.value
            if !Task.isCancelled { self?.show(data) }
        }
    }

    private func show(_ data: MapData) {
        map = data
        hovered = nil
    }

    // MARK: Asking

    func askAbout(_ id: NodeID) {
        if id != target { lookInsideTarget = nil }
        askTarget = id == navigation.current ? nil : id
        departedTarget = nil
        chat.isOpen = true
    }

    /// What would be sent about the current target.
    func draft(_ question: String, lookInside: Bool = false) -> Draft? {
        guard let snapshot, let facts = Facts.make(target, in: snapshot) else { return nil }
        let wanted = lookInside && snapshot.info(target)?.kind == .folder
        let folder = wanted
            ? LookInside(path: snapshot.path(of: target), identity: snapshot.identity(of: target)) : nil
        return ask.draft(question, facts: facts, node: target, lookInside: folder)
    }

    func prompt(for question: String) -> String { draft(question)?.prompt ?? "" }

    func send(_ draft: Draft) { ask.send(draft) }

    func send(_ question: String, lookInside: Bool = false) {
        draft(question, lookInside: lookInside).map(send)
    }

    /// Shows an item in the list and map, leaving the conversation where it is.
    func reveal(_ id: NodeID) {
        guard let info = snapshot?.info(id) else { return }
        let asked = target
        enter(info.parent ?? 0)
        askTarget = asked == navigation.current ? nil : asked
        tab = .all
        guard info.parent != nil else { return }
        selection = id
        Task {
            await layoutTask?.value
            hovered = "\(id)"
        }
    }

    #if DEBUG
    /// Fixed figures for checking the start screen without scanning.
    func showSampleScan(waiting: Bool) {
        let url = URL(fileURLWithPath: "/", isDirectory: true)
        scanning = ScanProgress(url: url, bytes: 128_400_000_000, items: 1_284_113,
                                folder: "/Users/sample/Library/Developer/Xcode/DerivedData/Sample-abcdefgh/Build/"
                                    + "Intermediates.noindex/Sample.build/Debug/Objects-normal/arm64")
        waitingOn = waiting ? "/Users/sample/Library/CloudStorage/Drive" : nil
    }
    #endif

    // MARK: Collecting and removing

    func collect(_ id: NodeID) {
        guard let snapshot else { return }
        removal.announced = nil
        collector.add(id, from: snapshot, scanComplete: isComplete)
    }

    var canCollectSelected: Bool {
        screen == .browser && isComplete && !isTyping && collector.stage == .idle && selection != nil
    }

    func collectSelected() {
        if canCollectSelected, let selection { collect(selection) }
    }

    // MARK: Quitting

    var hasUnfinishedWork: Bool { isRemoving || ask.isRunning }

    /// Lets a removal finish, and stops a question so that no CLI is left running.
    func finishBeforeQuitting() async {
        ask.cancel()
        await stopQuestions()
        while isRemoving {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Derives the shown tree again after something was removed or put back.
    func rebuild() async {
        guard let base, let before = snapshot else { return }
        let number = scanNumber
        let gone = Array(removal.records.keys)
        let after = await Task.detached { base.removing(gone) }.value
        // A scan started meanwhile has its own tree.
        guard number == scanNumber else { return }
        let trail = before.ancestors(of: navigation.current)
        let asked = target
        snapshot = after
        collector.refresh(from: after)
        navigation = navigation.recovering(trail: trail) { after.info($0) != nil }
        keepConversation(about: asked, before: before, after: after)
        if let selection, after.info(selection) == nil { self.selection = nil }
        refreshVolumes()
        volume = volume.flatMap { old in volumes.first { $0.url == old.url } }
        refreshLayout()
        await layoutTask?.value
    }

    /// The answer and its rows stay on screen when the item asked about is removed.
    private func keepConversation(about asked: NodeID, before: DiskSnapshot, after: DiskSnapshot) {
        if after.info(asked) == nil {
            departedTarget = departedTarget ?? before.info(asked)
            askTarget = asked
        } else {
            departedTarget = nil
        }
    }
}
