import DiskEngine
import DiskInsight
import Foundation

/// Moving through the tree, collecting from it and asking about it.
extension AppModel {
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
        duplicates.reset()
        expandedProblem = nil
        lookInsideTarget = nil
        askTarget = nil
        departedTarget = nil
        hovered = nil
        selection = nil
        prioritizeCurrent()
        takeLatest()
        refreshLayout()
    }

    // MARK: Asking

    func askAbout(_ id: NodeID) {
        guard scanning == nil else { return }
        setTarget(id)
        chat.isOpen = true
    }

    private func setTarget(_ id: NodeID) {
        if id != target { lookInsideTarget = nil }
        askTarget = id == navigation.current ? nil : id
        departedTarget = nil
    }

    /// The row picked in a list, which the chat is then about. Selecting from code leaves the chat.
    var picked: NodeID? {
        get { selection }
        set {
            let old = selection
            selection = newValue
            guard scanning == nil else { return }
            if let newValue {
                // A row that offers Undo is no longer in the scan.
                if snapshot?.info(newValue) != nil { setTarget(newValue) }
            } else if let old, old == askTarget {
                setTarget(navigation.current)
            }
        }
    }

    /// Goes back to asking about the open folder.
    func askAboutOpenFolder() {
        selection = nil
        setTarget(navigation.current)
    }

    /// What would be sent about the current target.
    func draft(_ question: String, lookInside: Bool = false) -> Draft? {
        guard isComplete, let snapshot, let facts = Facts.make(target, in: snapshot) else { return nil }
        let wanted = lookInside && snapshot.info(target)?.kind == .folder
        let folder = wanted
            ? LookInside(path: snapshot.path(of: target), identity: snapshot.identity(of: target)) : nil
        return ask.draft(question, facts: facts, node: target, lookInside: folder, scanned: rememberedDate)
    }

    func prompt(for question: String) -> String { draft(question)?.prompt ?? "" }

    func send(_ draft: Draft) {
        if isComplete { ask.send(draft) }
    }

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
        guard isComplete, let snapshot else { return }
        removal.announced = nil
        collector.add(id, from: snapshot, scanComplete: isComplete)
    }

    var canCollectSelected: Bool {
        guard screen == .browser, isComplete, !isTyping, collector.stage == .idle, let selection,
              viewMode != .duplicates else { return false }
        return viewMode != .largeFiles || files.blocked(selection) == nil
    }

    func collectSelected() {
        if canCollectSelected, let selection { collect(selection) }
    }

    func openReview() {
        if isComplete { collector.openReview() }
    }

    /// What dragging an item carries, which is nothing while the scan runs.
    func dragProvider(for id: NodeID?) -> NSItemProvider {
        DragPayload.provider(for: isComplete ? id : nil)
    }
}
