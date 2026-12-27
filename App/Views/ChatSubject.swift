import DiskEngine
import DiskInsight

/// What a chat column is about, and how its questions are written and sent.
struct ChatSubject {
    /// Where its answers are kept.
    let node: NodeID
    let questions: [String]
    /// Whether the questions are the user's own list.
    var canEditQuestions = false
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
            questions: model.questions.items, canEditQuestions: true, canLookInside: info?.kind == .folder,
            unavailable: model.isComplete ? nil : AppModel.unavailableReason,
            draft: { model.draft($0, lookInside: $1) }, send: { model.send($0) })
    }

    @MainActor static func quickClean(_ model: AppModel) -> ChatSubject {
        let one = model.quickRow != nil
        let titles = one ? ["What is this?", "Is it safe to remove?"]
            : ["Which of these are safest to remove?", "What would I lose?",
               "What will be slow or need downloading again?"]
        return ChatSubject(
            node: model.quickNode, questions: titles, canLookInside: model.quickRow?.isOneFolder == true,
            unavailable: model.canAskQuick ? nil : "Available when the search or removal has finished",
            draft: { question, _ in model.quickDraft(question) }, send: { model.sendQuick($0) })
    }
}
