import DiskEngine
import DiskInsight
import Foundation

/// Asking about what Quick Clean lists. The prompt holds what the list shows and reads no file.
extension AppModel {
    private var quickRows: [QuickCleanRow] { quick.safeRows + quick.cacheRows }

    var quickRow: QuickCleanRow? { quick.subject.flatMap { path in quickRows.first { $0.id == path } } }

    /// Where the answers about the current subject are kept.
    var quickNode: NodeID { quick.chatKey(for: quickRow?.id) }

    var quickSubjectTitle: String {
        quickRow.map { DisplayText.escaped($0.name) } ?? "All \(Format.count(quickRows.count, "suggestion"))"
    }

    var canAskQuick: Bool { !quick.isFinding && !quick.isRemoving && !quickRows.isEmpty }

    /// Opens the chat about one row, or all of them. Nothing is sent.
    func askQuick(about row: QuickCleanRow?) {
        if row?.id != quick.subject {
            ask.cancel()
            quick.subject = row?.id
            quick.looksInside = false
        }
        quick.chatOpen = true
    }

    func quickDraft(_ question: String) -> Draft? {
        guard screen == .quickClean, canAskQuick else { return nil }
        let row = quickRow
        let list = CleanListFacts((row.map { [$0] } ?? quickRows).map(facts), freeBytes: quick.freeBytes)
        let folder = row.flatMap { row in
            quick.looksInside ? LookInside(path: row.item.item.path, identity: row.item.item.identity) : nil
        }
        return ask.draft(question, node: quickNode, lookInside: folder) {
            PromptBuilder().prompt(cleaning: list, history: $0, question: question)
        }
    }

    func sendQuick(_ draft: Draft) {
        if canAskQuick { ask.send(draft) }
    }

    private func facts(_ row: QuickCleanRow) -> CleanFacts {
        CleanFacts(
            name: row.name, category: row.item.category.label, location: row.location, bytes: row.item.bytes,
            files: row.item.fileCount, modified: row.item.modified,
            verdict: row.item.category.verdict.rawValue, reason: row.item.category.reason,
            appIsOpen: quick.blockedNote(row) != nil, ticked: quick.isTicked(row))
    }
}
