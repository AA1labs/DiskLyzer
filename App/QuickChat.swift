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
            quick.looksInside && row.isOneFolder
                ? row.items.first.map { LookInside(path: $0.item.path, identity: $0.item.identity) } : nil
        }
        return ask.draft(question, node: quickNode, lookInside: folder) {
            PromptBuilder().prompt(cleaning: list, history: $0, question: question)
        }
    }

    func sendQuick(_ draft: Draft) {
        if canAskQuick { ask.send(draft) }
    }

    private func facts(_ row: QuickCleanRow) -> CleanFacts {
        let first = row.items[0]
        let isTool = row.kind == .tool
        return CleanFacts(
            name: row.name, category: isTool ? first.category.label : row.kind.title,
            location: row.location(separator: ", "), bytes: row.bytes,
            files: row.fileCount, modified: row.modified,
            verdict: row.kind.verdict.rawValue, reason: isTool ? first.category.reason : row.guide.summary,
            appIsOpen: quick.blockedNote(row) != nil, ticked: quick.isTicked(row))
    }
}
