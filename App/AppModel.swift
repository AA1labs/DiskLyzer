import DiskEngine
import DiskInsight
import Foundation
import Observation

@Observable @MainActor final class AppModel {
    enum Screen { case start, browser, applications, quickClean, leftovers, installers }
    enum Tab: String, CaseIterable { case toFree = "To free", all = "All folders" }
    enum ViewMode: String, CaseIterable {
        case sunburst = "Sunburst", bars = "Bars", largeFiles = "Large Files", duplicates = "Duplicates"
        /// A list of files in place of the map.
        var isFileList: Bool { self == .largeFiles || self == .duplicates }
    }
    typealias ScanFunction = @Sendable (URL, ScanControl) -> AsyncThrowingStream<ScanUpdate, Error>

    typealias RescanFunction = @Sendable (DiskSnapshot, ScanChanges, ScanControl)
        -> AsyncThrowingStream<ScanUpdate, Error>
    typealias WatchFunction = @Sendable (String, UInt64) -> (any ChangeSource)?

    var screen = Screen.start
    /// The scan's tree without what has since been removed.
    var snapshot: DiskSnapshot?
    /// The tree as scanned, from which `snapshot` is derived so that removals can be undone.
    var base: DiskSnapshot?
    /// Nil unless a scan is running. The start screen shows it.
    private(set) var scanning: ScanProgress?
    private(set) var scanError: String?
    /// When the scan that is still open finished.
    var scannedAt: Date?
    var volume: VolumeInfo?
    private(set) var volumes: [VolumeInfo] = []
    var volumeSource: () -> [VolumeInfo] = VolumeInfo.mounted
    let disks = DiskActions()
    var navigation = Navigation()
    private(set) var map = MapData()
    private(set) var scanTask: Task<Void, Never>?
    private(set) var layoutTask: Task<Void, Never>?
    var askTarget: NodeID?
    /// The item being asked about, as it was, when it has since been removed.
    var departedTarget: NodeInfo?
    var removal = RemovalLog()
    /// The folder the scan cannot get an answer from, usually because macOS is asking the user.
    private(set) var waitingOn: String?
    private var scanControl = ScanControl()
    /// The newest picture of a running scan.
    private var live = LiveScan()
    /// The root's finished folders in the picture that is shown.
    private var finishedFolders: Set<NodeID> = []
    private var isLayingOut = false
    /// The least time between two chart refreshes.
    var liveRefresh = Duration.milliseconds(500)
    /// True once `snapshot` is the whole tree. Until then nothing may be removed or sent.
    var isComplete = false
    private(set) var scanNumber = 0
    /// Nil until the user picks one, and again for a new scan.
    private var pickedTab: Tab?
    var tab: Tab {
        get { pickedTab ?? .toFree }
        set {
            if newValue != tab { expandedProblem = nil }
            pickedTab = newValue
        }
    }
    /// The problem row that shows its details. It follows the selection.
    var expandedProblem: ExpandedProblem?
    /// The item for which "Let it look inside" is ticked.
    var lookInsideTarget: NodeID?
    var viewMode = ViewMode.sunburst {
        didSet { if viewMode != oldValue { changeView() } }
    }
    let files = LargeFilesModel()
    var duplicates: DuplicatesModel
    var quick: QuickCleanModel
    var leftovers: SweepModel
    var installers: SweepModel
    let trash: TrashModel
    /// The view to show once the running scan has finished.
    var wantedView: ViewMode?
    /// The list that was asked for before there was a scan.
    var scanNeededFor: ViewMode?
    /// When something in a scan was last moved to the Trash or put back.
    var trashMovedAt: ContinuousClock.Instant?
    /// The block id under the pointer, shared by the map and the list.
    let hover = HoverState()
    var hovered: String? {
        get { hover.id }
        set { hover.move(to: newValue) }
    }
    /// The list selection, which "Collect Selected" acts on.
    var selection: NodeID? {
        didSet { if selection != oldValue { expandSelection() } }
    }
    /// True while the question field has the keyboard, so Command-Delete edits text.
    var isTyping = false
    var ask: AskModel
    var collector: CollectorModel
    let chat: ChatPane
    let questions: QuestionList
    var uninstall: UninstallModel
    var rootURL: URL?
    /// The last finished scan, as kept on disk.
    let memory: ScanMemory
    let stopQuestions: @Sendable () async -> Void
    private let scanFolder: ScanFunction
    private let rescanFolder: RescanFunction
    let watch: WatchFunction
    /// Knows what changed since the open scan, so that a rescan can leave the rest unread.
    var watcher: (any ChangeSource)?

    init(ask run: AskFunction? = nil, cleaner: Cleaner = Cleaner(), defaults: UserDefaults = .standard,
         scanFolder: ScanFunction? = nil, rescanFolder: RescanFunction? = nil, watch: WatchFunction? = nil,
         uninstall: UninstallModel? = nil, quick: QuickCleanModel? = nil, duplicates: DuplicatesModel? = nil,
         leftovers: SweepModel? = nil, installers: SweepModel? = nil, trash: TrashModel? = nil,
         store: ScanStore? = nil) {
        memory = ScanMemory(store: store, defaults: defaults)
        self.quick = quick ?? QuickCleanModel()
        self.duplicates = duplicates ?? DuplicatesModel()
        self.leftovers = leftovers ?? SweepModel(kind: .leftovers)
        self.installers = installers ?? SweepModel(kind: .installers)
        self.trash = trash ?? TrashModel()
        self.scanFolder = scanFolder ?? { DiskScanner().scan(root: $0, control: $1) }
        self.rescanFolder = rescanFolder ?? { DiskScanner().rescan(from: $0, changes: $1, control: $2) }
        // A made-up scan has nothing on the disk to watch.
        let real: WatchFunction = { ChangeWatcher(root: $0, since: $1) }
        let none: WatchFunction = { _, _ in nil }
        self.watch = watch ?? (scanFolder == nil ? real : none)
        self.uninstall = uninstall ?? UninstallModel()
        let client = AssistantClient()
        ask = AskModel(run: run ?? { client.ask($0, prompt: $1, lookInside: $2, model: $3) }, defaults: defaults)
        stopQuestions = { await client.waitUntilStopped() }
        collector = CollectorModel(cleaner: cleaner)
        chat = ChatPane(defaults: defaults)
        questions = QuestionList(defaults: defaults)
        ask.resolve = { [weak self] items, node in
            // An answer about Quick Clean gets no removal rows.
            guard node < QuickCleanModel.firstChatKey else { return nil }
            return self?.base.map { SuggestionList.resolve(items, from: node, in: $0) }
        }
        refreshVolumes()
        self.trash.isBusyElsewhere = { [weak self] in self?.isMovingItems ?? false }
        self.trash.emptied = { [weak self] left in self?.trashWasEmptied(left: left) }
        loadRememberedScan()
    }

    /// `gone` leaves out what was just ejected, should macOS still list it.
    func refreshVolumes(dropping gone: Set<URL> = []) {
        volumes = disks.shown(volumeSource()).filter { !gone.contains($0.url) }
    }

    // MARK: Scanning

    /// Node ids belong to one scan, so the tree stays until a removal is over.
    var isRemoving: Bool { isMovingItems || trash.isBusy }

    /// Something is on its way to the Trash or back, or being deleted.
    var isMovingItems: Bool {
        removal.pending > 0 || collector.stage == .removing || uninstall.isRemoving || quick.isRemoving
            || duplicates.isMoving || leftovers.isRemoving || installers.isRemoving
    }

    /// A rescan of the open scan's folder reads only what changed, unless `full` or the changes
    /// are not known.
    func scan(_ url: URL, full: Bool = false) {
        guard !isRemoving else { return }
        let path = Self.realPath(url)
        var previous: (tree: DiskSnapshot, watcher: any ChangeSource)?
        if !full, isComplete, let base, base.rootPath == path, let watcher, watcher.state == .ready {
            previous = (base, watcher)
        }
        scanTask?.cancel()
        memory.flush()
        discardResults()
        rootURL = url
        scanControl = ScanControl()
        scanNumber += 1
        refreshVolumes()
        let resolved = url.resolvingSymlinksInPath().path
        volume = volumes.first { $0.url.path == resolved }
        screen = .start
        scanning = ScanProgress(url: url, used: volume.flatMap { ScanGauge.used(total: $0.total, free: $0.free) })
        // Watching begins before the scan, so that nothing falls between them.
        watcher = watch(path, ChangeWatcher.currentEventID())
        start(url, from: previous)
    }

    /// The path as the engine writes it.
    private static func realPath(_ url: URL) -> String {
        guard let real = realpath(url.path, nil) else { return url.path }
        defer { free(real) }
        return String(cString: real)
    }

    /// Forgets the tree and everything that refers to it.
    private func discardResults() {
        layoutTask?.cancel()
        isLayingOut = false
        live = LiveScan()
        finishedFolders = []
        isComplete = false
        snapshot = nil
        base = nil
        scanning = nil
        wantedView = nil
        scanNeededFor = nil
        scannedAt = nil
        scanError = nil
        navigation = Navigation()
        map = MapData()
        pickedTab = nil
        hovered = nil
        selection = nil
        expandedProblem = nil
        lookInsideTarget = nil
        askTarget = nil
        departedTarget = nil
        removal = RemovalLog(settle: removal.settle)
        waitingOn = nil
        ask.reset()
        collector.reset()
        files.reset()
        duplicates.reset()
        watcher = nil
    }

    private func start(_ url: URL, from previous: (tree: DiskSnapshot, watcher: any ChangeSource)?) {
        let control = scanControl
        let stream = previous == nil ? scanFolder(url, control) : nil
        scanTask = Task { [weak self, scanFolder, rescanFolder] in
            var updates = stream
            if let previous {
                let changes = await previous.watcher.changes()
                if Task.isCancelled { return }
                updates = changes.map { rescanFolder(previous.tree, $0, control) } ?? scanFolder(url, control)
            }
            guard let updates else { return }
            do {
                for try await update in updates {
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
        if update.isComplete { complete(update) } else { progress(update) }
    }

    private func progress(_ update: ScanUpdate) {
        scanning = scanning?.updated(by: update)
        let now = ContinuousClock.now
        live = live.taking(update.snapshot, finished: update.finishedFolders)
        // A layout that takes long is left to finish, or none would ever be shown.
        let isDue = live.shownAt.map { now - $0 >= liveRefresh } ?? true
        guard screen == .browser, isDue, !isLayingOut else { return }
        takeLatest()
        refreshLayout(keepingHover: true)
    }

    /// Whoever opened the chart early stays where they are.
    private func complete(_ update: ScanUpdate) {
        let wasOpened = live.isOpened
        live = LiveScan()
        scanning = nil
        isComplete = true
        base = update.snapshot
        snapshot = update.snapshot
        scannedAt = .now
        if let wantedView { viewMode = wantedView }
        wantedView = nil
        if !wasOpened { screen = .browser }
        refreshLayout(keepingHover: true)
        rememberScan(now: true)
    }

    /// Makes the newest partial picture the one that is shown.
    func takeLatest() {
        guard scanning != nil, let latest = live.latest else { return }
        snapshot = latest
        finishedFolders = live.finished
        live.shownAt = .now
    }

    // MARK: The chart while scanning

    var canOpenChart: Bool { live.latest != nil }

    /// Opens the chart before the scan has ended.
    func openChart() {
        guard scanning != nil, live.latest != nil else { return }
        live.isOpened = true
        wantedView = nil
        takeLatest()
        screen = .browser
        enter(0)
        prioritizeCurrent()
        refreshLayout()
    }

    /// Has the folder on screen read before the rest.
    func prioritizeCurrent() {
        guard scanning != nil else { return }
        let shown = screen == .browser && navigation.current != 0
        scanControl.prioritize(shown ? navigation.current : nil)
    }

    /// Whether the figures of `id` may still grow. Only the root's own folders are known to be finished.
    func isPartial(_ id: NodeID) -> Bool {
        guard !isComplete, let snapshot else { return false }
        let trail = snapshot.ancestors(of: id)
        return trail.count < 2 || !finishedFolders.contains(trail[1])
    }

    /// Gives up on folders that do not answer and finishes with what was read.
    func skipWaiting() { scanControl.skipWaiting() }

    /// Stops the scan, throws away what it had read and brings the remembered one back.
    func cancelScan() {
        guard scanning != nil else { return }
        scanTask?.cancel()
        ask.cancel()
        discardResults()
        screen = .start
        loadRememberedScan()
    }

    /// Closes the finished scan, so that nothing of it is on screen.
    func closeScan() {
        ask.cancel()
        discardResults()
        rootURL = nil
        volume = nil
        if screen == .browser { screen = .start }
    }

    private func fail(_ error: Error) {
        ask.cancel()
        discardResults()
        screen = .start
        scanError = error.localizedDescription
        loadRememberedScan()
    }

    func rescan() {
        if let rootURL, isComplete, screen == .browser { scan(rootURL) }
    }

    /// Reads every folder again.
    func fullRescan() {
        if let rootURL, isComplete { scan(rootURL, full: true) }
    }

    /// A running scan goes on behind the start screen.
    func showStart() {
        guard !isRemoving else { return }
        ask.cancel()
        duplicates.stop()
        if screen == .quickClean { quick.close() }
        sweep?.close()
        refreshVolumes()
        screen = .start
        prioritizeCurrent()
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

    /// Quick Clean needs no scan either, and waits for a running one.
    func showQuickClean() {
        guard scanning == nil, !isRemoving else { return }
        ask.cancel()
        duplicates.stop()
        screen = .quickClean
        quick.open(trashIsStale: status(of: .trash) == .notChecked)
    }

    /// Leftovers and Old Installers need no scan, and wait for a running one.
    func showSweep(_ kind: SweepModel.Kind) {
        guard scanning == nil, !isRemoving else { return }
        ask.cancel()
        duplicates.stop()
        let list = kind == .leftovers ? leftovers : installers
        screen = kind == .leftovers ? .leftovers : .installers
        list.open(appsMovedAt: uninstall.trashMovedAt)
    }

    /// What belongs to the view that was left does not carry over.
    private func changeView() {
        selection = nil
        expandedProblem = nil
        hovered = nil
        if viewMode != .duplicates { duplicates.stop() }
        refreshFiles()
    }

    /// A refresh of the same folder keeps the pointer on its block.
    func refreshLayout(keepingHover: Bool = false) {
        layoutTask?.cancel()
        refreshFiles()
        guard let snapshot else { return }
        let node = navigation.current
        let fill = node == 0 ? space?.fill ?? 1 : 1
        let isFinal = isComplete
        isLayingOut = true
        layoutTask = Task { [weak self] in
            let data = await Task.detached {
                MapData(snapshot: snapshot, node: node, fill: fill, isFinal: isFinal)
            }.value
            if !Task.isCancelled { self?.show(data, keepingHover: keepingHover) }
        }
    }

    private func show(_ data: MapData, keepingHover: Bool) {
        isLayingOut = false
        map = data
        if !keepingHover || !data.layout.blocks.contains(where: { $0.id == hovered }) { hovered = nil }
    }

    /// No Undo is offered for what is no longer there.
    private func trashWasEmptied(left: UInt64?) {
        checkTrash()
        removal.announced = nil
        uninstall.forgetEmptied()
        leftovers.forgetEmptied()
        installers.forgetEmptied()
        quick.trashNowHolds(left)
        refreshScanVolume()
        refreshLayout()
        rememberScan(now: false)
    }

    #if DEBUG
    /// Fixed figures for checking the start screen without scanning. A folder scan has no `used`.
    func showSampleScan(waiting: Bool, isFolder: Bool = false) {
        let url = URL(fileURLWithPath: isFolder ? "/Users/sample/Projects" : "/", isDirectory: true)
        let used: UInt64? = isFolder ? nil : 410_000_000_000
        let found: UInt64 = 191_500_000_000
        scanning = ScanProgress(url: url, bytes: found, items: 1_284_113, used: used,
                                gauge: ScanGauge.empty.taking(found: found, used: used))
        waitingOn = waiting ? "/Users/sample/Library/CloudStorage/Drive" : nil
    }

    /// Shows the finished scan as if it were still running, with every other folder unfinished.
    func showSampleLive(chart: Bool) {
        guard let tree = snapshot, let url = rootURL, let root = tree.info(0) else { return }
        let folders = tree.children(of: 0).filter { $0.kind == .folder }
        let finished = Set(folders.enumerated().filter { $0.offset % 2 == 1 }.map(\.element.id))
        discardResults()
        screen = .start
        scanning = ScanProgress(url: url, bytes: root.bytes, items: root.fileCount + root.folderCount)
        live = live.taking(tree, finished: finished)
        if chart { openChart() }
    }
    #endif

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
        let place = navigation.current
        collector.refresh(from: after)
        navigation = navigation.recovering(trail: trail) { after.info($0) != nil }
        if navigation.current != place { duplicates.reset() }
        keepConversation(about: asked, before: before, after: after)
        if let selection, after.info(selection) == nil { self.selection = nil }
        refreshScanVolume()
        refreshLayout()
        rememberScan(now: false)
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
