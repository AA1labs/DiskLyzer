import DiskInsight
import Foundation
import Observation

/// The questions offered above the chat field, which the user can change.
@Observable @MainActor final class QuestionList {
    static let standard = QuickQuestion.allCases.map(\.text)
    static let limit = 12
    static let lengthLimit = 500
    private static let key = "quickQuestions"

    private(set) var items: [String]
    var isEditing = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        items = defaults.stringArray(forKey: Self.key).map(Self.cleaned) ?? Self.standard
    }

    /// The standard list is not stored, so that later versions can improve it.
    func save(_ questions: [String]) {
        items = Self.cleaned(questions)
        if items == Self.standard {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(items, forKey: Self.key)
        }
    }

    /// Without blanks and repeats, each on one line and of a sensible length.
    static func cleaned(_ questions: [String]) -> [String] {
        var seen = Set<String>()
        let lines = questions.map {
            String($0.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(lengthLimit))
        }
        return Array(lines.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(limit))
    }
}
