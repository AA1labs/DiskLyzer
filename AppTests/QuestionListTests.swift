import Foundation
import Testing
@testable import DiskLyzer

@MainActor struct QuestionListTests {
    private let defaults = UserDefaults(suiteName: "questions-\(UUID().uuidString)")!

    @Test func startsWithTheStandardQuestions() {
        #expect(QuestionList(defaults: defaults).items == QuestionList.standard)
    }

    @Test func changesAreKeptAndCleaned() {
        QuestionList(defaults: defaults).save(["  Who made\nthis? ", "", "Who made this?", "Is it old?"])
        #expect(QuestionList(defaults: defaults).items == ["Who made this?", "Is it old?"])
    }

    @Test func anEmptyListStaysEmptyUntilRestored() {
        let list = QuestionList(defaults: defaults)
        list.save([])
        #expect(QuestionList(defaults: defaults).items.isEmpty)
        list.save(QuestionList.standard)
        #expect(defaults.object(forKey: "quickQuestions") == nil)
        #expect(QuestionList(defaults: defaults).items == QuestionList.standard)
    }

    @Test func numberAndLengthAreLimited() {
        let cleaned = QuestionList.cleaned((0..<40).map { "\($0) " + String(repeating: "a", count: 900) })
        #expect(cleaned.count == QuestionList.limit && cleaned.allSatisfy { $0.count <= QuestionList.lengthLimit })
    }

    @Test func theChatOffersThem() {
        let model = AppModel(defaults: defaults)
        model.questions.save(["Is it old?"])
        let subject = ChatSubject.node(nil, in: model)
        #expect(subject.questions == ["Is it old?"] && subject.canEditQuestions)
        #expect(!ChatSubject.quickClean(model).canEditQuestions && !ChatSubject.sweep(model).canEditQuestions)
    }
}
