import DiskEngine
import DiskInsight
import Foundation
import Observation

@Observable @MainActor final class AppModel {
    enum Screen { case start, browser }
    enum Tab: String, CaseIterable { case all = "All", problems = "Problems" }
    enum ViewMode: String, CaseIterable { case sunburst = "Sunburst", bars = "Bars" }

    private(set) var screen = Screen.start
    private(set) var snapshot: DiskSnapshot?
    private(set) var isComplete = false
    private(set) var scanError: String?
    private(set) var volume: VolumeInfo?
    private(set) var volumes: [VolumeInfo] = []
    private(set) var navigation = Navigation()
    private(set) var map = MapData()
    private(set) var scanTask: Task<Void, Never>?
    private(set) var layoutTask: Task<Void, Never>?
    private(set) var askTarget: NodeID?
    /// The item being asked about, as it was, when it has since been removed.
    private(set) var departedTarget: NodeInfo?
    /// What happened to the items removed during this scan.
    private(set) var removals: [NodeID: RemovalOutcome] = [:]
    /// The folder the scan cannot get an answer from, usually because macOS is asking the user.
    private(set) var waitingOn: String?
    private var scanControl = ScanControl()
    private var scanNumber = 0
    var tab = Tab.all
    var viewMode = ViewMode.sunburst
    /// The block id under the pointer, shared by the map and the list.
    var hovered: String?
    /// The list selection, which "Collect Selected" acts on.
    var selection: NodeID?
    /// True while the question field has the keyboard, so Command-Delete edits text.
    var isTyping = false
    var ask: AskModel
    var collector: CollectorModel
    let chat: ChatPane
    private var rootURL: URL?
    private let stopQuestions: @Sendable () async -> Void

    init(ask run: AskFunction? = nil, cleaner: Cleaner = Cleaner(), defaults: UserDefaults = .standard) {
        let client = AssistantClient()
        ask = AskModel(run: run ?? { client.ask($0, prompt: $1, lookInside: $2) }, defaults: defaults)
        stopQuestions = { await client.waitUntilStopped() }
        collector = CollectorModel(cleaner: cleaner)
        chat = ChatPane(defaults: defaults)
        ask.resolve = { [weak self] items, node in
            self?.snapshot.map { SuggestionList.resolve(items, from: node, in: $0) }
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

    // MARK: Scanning

    /// Node ids belong to one scan, so the tree stays until a removal is over.
    private var isRemoving: Bool { collector.stage == .removing }

    func scan(_ url: URL) {
        guard !isRemoving else { return }
        scanTask?.cancel()
        layoutTask?.cancel()
        rootURL = url
        snapshot = nil
        isComplete = false
        scanError = nil
        navigation = Navigation()
        map = MapData()
        hovered = nil
        selection = nil
        askTarget = nil
        departedTarget = nil
        removals = [:]
        waitingOn = nil
        scanControl = ScanControl()
        scanNumber += 1
        ask.reset()
        collector.reset()
        refreshVolumes()
        let path = url.resolvingSymlinksInPath().path
        volume = volumes.first { $0.url.path == path }
        screen = .browser
        let control = scanControl
        scanTask = Task { [weak self] in
            do {
                for try await update in DiskScanner().scan(root: url, control: control) {
                    if Task.isCancelled { return }
                    self?.receive(update)
                }
            } catch {
                self?.fail(error)
            }
        }
    }

    private func receive(_ update: ScanUpdate) {
        snapshot = update.snapshot
        isComplete = update.isComplete
        waitingOn = update.waitingOn
        refreshLayout()
    }

    /// Gives up on folders that do not answer and finishes with what was read.
    func skipWaiting() { scanControl.skipWaiting() }

    private func fail(_ error: Error) {
        scanError = error.localizedDescription
        screen = .start
    }

    func rescan() {
        if let rootURL, screen == .browser { scan(rootURL) }
    }

    func showStart() {
        guard !isRemoving else { return }
        scanTask?.cancel()
        waitingOn = nil
        ask.cancel()
        refreshVolumes()
        screen = .start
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
        let complete = isComplete
        let fill = node == 0 ? space?.fill(isComplete: complete) ?? 1 : 1
        layoutTask = Task { [weak self] in
            let data = await Task.detached {
                MapData(snapshot: snapshot, node: node, fill: fill, isComplete: complete)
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

    // MARK: Collecting and removing

    func collect(_ id: NodeID) {
        guard let snapshot else { return }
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

    /// Removes what the user confirmed, then takes it out of the tree.
    func confirmRemoval() async {
        let method: RemovalMethod = collector.stage == .confirmTrash ? .trash : .permanent
        let number = scanNumber
        let gone = await collector.confirm()
        // A scan started meanwhile has its own tree.
        guard number == scanNumber else { return }
        record(collector.results, method: method)
        guard let before = snapshot, !gone.isEmpty else { return refreshVolumes() }
        let trail = before.ancestors(of: navigation.current)
        let asked = target
        let after = await Task.detached { before.removing(gone) }.value
        guard number == scanNumber else { return }
        snapshot = after
        collector.refresh(from: after)
        navigation = navigation.recovering(trail: trail) { after.info($0) != nil }
        keepConversation(about: asked, before: before, after: after)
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
        }
    }

    private func record(_ results: [RemovalResult], method: RemovalMethod) {
        for result in results {
            removals[result.item.id] = if let error = result.error {
                .failed(error)
            } else {
                method == .trash ? .trashed : .deleted
            }
        }
    }
}
