import Foundation

/// A folder an answer proposes to remove. It is only a proposal: nothing acts on it by itself.
public struct Suggestion: Equatable, Sendable {
    /// Relative to the item asked about, where "." is that item.
    public let path: String
    public let components: [String]

    init(path: String, components: [String]) {
        self.path = path
        self.components = components
    }
}

/// An answer in order: its Markdown, and the folders it proposes where it mentions them.
public enum AnswerSegment: Equatable, Sendable {
    case text(String)
    case item(Suggestion)
}

public enum Suggestions {
    static let opening = "[[remove:"
    static let limit = 12

    /// Splits an answer, finished or still arriving, at the lines that hold only a marker. A marker,
    /// or a partly typed one, is never part of the text. Inside a code block it is ordinary text.
    public static func parse(_ answer: String) -> [AnswerSegment] {
        let lines = answer.components(separatedBy: "\n")
        let unterminated = answer.unicodeScalars.last != "\n" ? lines.count - 1 : nil
        var segments: [AnswerSegment] = []
        var text: [String] = []
        var fence: String?
        // Keyed by bytes, because two spellings that compare equal are two different files.
        var named: Set<[UInt8]> = []
        for (index, line) in lines.enumerated() {
            let content = afterBullet(line.trimmingCharacters(in: .whitespacesAndNewlines))
            if let open = fence {
                if closes(open, content) { fence = nil }
                text.append(line)
            } else if let path = markerBody(content) {
                guard let item = suggestion(path), named.count < limit || named.contains(Array(item.path.utf8))
                else { continue }
                named.insert(Array(item.path.utf8))
                if !text.isEmpty { segments.append(.text(text.joined(separator: "\n"))) }
                text = []
                segments.append(.item(item))
            } else if !(index == unterminated && !content.isEmpty && opening.hasPrefix(content)) {
                fence = opensFence(content)
                text.append(line)
            }
        }
        if !text.isEmpty { segments.append(.text(text.joined(separator: "\n"))) }
        return segments
    }

    public static func items(_ segments: [AnswerSegment]) -> [Suggestion] {
        segments.compactMap { if case .item(let item) = $0 { item } else { nil } }
    }

    /// The answer without any marker, for copying and for the history.
    public static func visibleText(_ segments: [AnswerSegment]) -> String {
        segments.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
    }

    /// Drops a list bullet or number, which may stand before a marker or a fence.
    private static func afterBullet(_ line: String) -> String {
        let number = line.prefix { $0.isASCII && $0.isNumber }
        var rest = line.dropFirst(number.count)
        let marks: [Character] = number.isEmpty ? ["-", "*", "+"] : [".", ")"]
        guard let mark = rest.first, marks.contains(mark), rest.dropFirst().first == " " else { return line }
        rest = rest.dropFirst()
        return String(rest.drop { $0 == " " })
    }

    /// What a marker line names: nil if the line is not one, and empty if the marker is broken.
    private static func markerBody(_ line: String) -> String? {
        guard line.hasPrefix(opening) else { return nil }
        let body = line.dropFirst(opening.count)
        guard body.contains("]]") else { return "" }
        // Words after the marker make it part of a sentence.
        guard body.hasSuffix("]]") else { return nil }
        let path = body.dropLast(2)
        return String(path.first == " " ? path.dropFirst() : path)
    }

    private static func opensFence(_ line: String) -> String? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let run = String(line.prefix { $0 == first })
        // Backticks later in the line make it inline code, not a block.
        guard run.count >= 3, first == "~" || !line.dropFirst(run.count).contains("`") else { return nil }
        return run
    }

    private static func closes(_ open: String, _ line: String) -> Bool {
        line.count >= open.count && line.allSatisfy { $0 == open.first }
    }

    /// Nil for anything but "." or a plain relative path. It splits on bytes, as the disk does.
    private static func suggestion(_ path: String) -> Suggestion? {
        if path == "." { return Suggestion(path: path, components: []) }
        let hasControls = path.unicodeScalars.contains { $0.properties.generalCategory == .control }
        guard !hasControls, !path.contains("]]") else { return nil }
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return Suggestion(path: path, components: parts)
    }
}
