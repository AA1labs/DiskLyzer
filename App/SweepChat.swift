import DiskEngine
import DiskInsight
import Foundation

/// Asking about what Leftovers or Old Installers list. The prompt holds what the list shows and
/// reads no file.
extension AppModel {
    var sweep: SweepModel? {
        switch screen {
        case .leftovers: leftovers
        case .installers: installers
        default: nil
        }
    }

    var sweepRow: FoundItem? { sweep.flatMap { list in list.items.first { $0.path == list.subject } } }

    var sweepNode: NodeID { sweep?.chatKey(for: sweepRow?.path) ?? 0 }

    var sweepSubjectTitle: String {
        sweepRow.map { DisplayText.escaped(($0.path as NSString).lastPathComponent) }
            ?? "All \(Format.count(sweep?.items.count ?? 0, "item"))"
    }

    var canAskSweep: Bool { sweep.map { !$0.isFinding && !$0.isRemoving && !$0.items.isEmpty } ?? false }

    /// Opens the chat about one row, or all of them. Nothing is sent.
    func askSweep(about item: FoundItem?) {
        guard let sweep else { return }
        if item?.path != sweep.subject {
            ask.cancel()
            sweep.subject = item?.path
        }
        sweep.chatOpen = true
    }

    func sweepDraft(_ question: String) -> Draft? {
        guard let sweep, canAskSweep else { return nil }
        let list = FoundListFacts((sweepRow.map { [$0] } ?? sweep.rows).map { facts($0, in: sweep) })
        return ask.draft(question, node: sweepNode, lookInside: nil) {
            PromptBuilder().prompt(found: list, history: $0, question: question)
        }
    }

    func sendSweep(_ draft: Draft) {
        if canAskSweep { ask.send(draft) }
    }

    private func facts(_ item: FoundItem, in sweep: SweepModel) -> FoundFacts {
        let file = (item.path as NSString).lastPathComponent
        var labels = ["Check first"]
        let kind: String
        switch item.kind {
        case .related(let related):
            kind = related.label
            labels.append("Not found on this Mac")
            if let shared = item.shared { labels.append("May be shared: \(shared)") }
        case .installer:
            kind = "Installer or disk image"
            if let app = item.installedName { labels.append("Name matches the installed app \(Self.redacted(app))") }
        }
        return FoundFacts(
            name: Self.redacted(file), kind: kind, location: Self.redacted(sweep.location(of: item)),
            bytes: item.bytes, files: item.files, modified: item.modified, created: item.created,
            labels: labels, ticked: sweep.ticked.contains(item.path))
    }

    /// File names can carry the user's name, which is not sent.
    private static func redacted(_ text: String) -> String {
        let user = NSUserName()
        guard user.count >= 3 else { return text }
        return text.replacingOccurrences(of: user, with: "user", options: .caseInsensitive)
    }
}

extension ChatSubject {
    @MainActor static func sweep(_ model: AppModel) -> ChatSubject {
        let titles = model.sweepRow != nil ? ["What is this?", "Is it safe to remove?"]
            : ["Which of these are safest to remove?", "What could I lose?"]
        return ChatSubject(
            node: model.sweepNode, questions: titles.map { Question(title: $0, text: $0) },
            fallback: titles[0], canLookInside: false,
            unavailable: model.canAskSweep ? nil : "Available when the search or removal has finished",
            draft: { question, _ in model.sweepDraft(question) }, send: { model.sendSweep($0) })
    }
}
