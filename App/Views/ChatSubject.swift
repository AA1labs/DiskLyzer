import DiskEngine
import DiskInsight

/// What a chat column is about, and how its questions are written and sent.
struct ChatSubject {
    struct Question: Hashable {
        let title: String
        let text: String
    }

    /// Where its answers are kept.
    let node: NodeID
    let questions: [Question]
    /// What "What is this?" sends when the field is empty.
    let fallback: String
    /// Whether "Let it look inside" is offered.
    let canLookInside: Bool
    /// Why nothing can be asked now.
    let unavailable: String?
    let draft: @MainActor (String, Bool) -> Draft?
    let send: @MainActor (Draft) -> Void

    @MainActor func ask(_ question: String, lookInside: Bool) {
        draft(question, lookInside).map(send)
    }
}

extension ChatSubject {
    /// The folder or file of a scan that is being asked about.
    @MainActor static func node(_ info: NodeInfo?, in model: AppModel) -> ChatSubject {
        ChatSubject(
            node: model.target,
            questions: QuickQuestion.allCases.map { Question(title: $0.shortText, text: $0.text) },
            fallback: QuickQuestion.whatIsThis.text, canLookInside: info?.kind == .folder,
            unavailable: model.isComplete ? nil : AppModel.unavailableReason,
            draft: { model.draft($0, lookInside: $1) }, send: { model.send($0) })
    }

    @MainActor static func quickClean(_ model: AppModel) -> ChatSubject {
        let one = model.quickRow != nil
        let titles = one ? ["What is this?", "Is it safe to remove?"]
            : ["Which of these are safest to remove?", "What would I lose?",
               "What will be slow or need downloading again?"]
        return ChatSubject(
            node: model.quickNode, questions: titles.map { Question(title: $0, text: $0) },
            fallback: titles[0], canLookInside: one,
            unavailable: model.canAskQuick ? nil : "Available when the search or removal has finished",
            draft: { question, _ in model.quickDraft(question) }, send: { model.sendQuick($0) })
    }
}
