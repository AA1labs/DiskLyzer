import Foundation

/// A folder an answer proposes to remove. It is only a proposal: nothing acts on it by itself.
public struct Suggestion: Equatable, Sendable {
    /// Relative to the item asked about, where "." is that item.
    public let path: String
    public let components: [String]
    public let reason: String
}

public enum Suggestions {
    static let tag = "disklyzer-remove"
    static let limit = 12
    private static let reasonLimit = 120

    /// Splits an answer, finished or still arriving, into the text to show and the proposals of its
    /// last finished block. The block and any partly typed start of it are never part of the text.
    public static func parse(_ answer: String) -> (visibleText: String, items: [Suggestion]) {
        var lines = answer.components(separatedBy: "\n")
        var shown: [String] = []
        var block: (fence: String, body: [String])?
        var lastBody: [String]?
        var other: String?
        var removed = false
        let unterminated = answer.unicodeScalars.last != "\n" ? lines.count - 1 : nil
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            let (fence, info) = split(line)
            if let open = block {
                if closes(open.fence, fence: fence, info: info) {
                    lastBody = open.body
                    block = nil
                } else {
                    block?.body.append(lines[index])
                }
            } else if fence.count >= 3 && info == tag {
                block = (fence, [])
                lastBody = nil
                removed = true
            } else if let open = other, closes(open, fence: fence, info: info) {
                other = nil
                shown.append(lines[index])
            } else if index == unterminated && mayBecomeOurs(fence: fence, info: info) {
                removed = true
            } else {
                if other == nil && fence.count >= 3 { other = fence }
                shown.append(lines[index])
            }
        }
        lines = shown
        let text = lines.joined(separator: "\n")
        return (removed ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text,
                lastBody.map(items) ?? [])
    }

    /// The run of backticks or tildes that starts a line, and what follows it.
    private static func split(_ line: String) -> (fence: String, info: String) {
        guard let first = line.first, first == "`" || first == "~" else { return ("", line) }
        let fence = String(line.prefix { $0 == first })
        return (fence, line.dropFirst(fence.count).trimmingCharacters(in: .whitespaces))
    }

    private static func closes(_ open: String, fence: String, info: String) -> Bool {
        info.isEmpty && fence.count >= open.count && fence.first == open.first
    }

    private static func mayBecomeOurs(fence: String, info: String) -> Bool {
        guard !fence.isEmpty else { return false }
        return info.isEmpty || (fence.count >= 3 && tag.hasPrefix(info))
    }

    private struct Entry: Decodable {
        let path: String
        let reason: String
    }

    private static func items(_ body: [String]) -> [Suggestion] {
        // Anything that is not the expected list proposes nothing.
        guard let entries = try? JSONDecoder().decode([Entry].self, from: Data(body.joined(separator: "\n").utf8))
        else { return [] }
        // Keyed by bytes, because two spellings that compare equal are two different files.
        var seen: Set<[UInt8]> = []
        let valid = entries.compactMap { entry -> Suggestion? in
            guard !hasControls(entry.reason), let components = components(of: entry.path),
                  seen.insert(Array(entry.path.utf8)).inserted else { return nil }
            return Suggestion(path: entry.path, components: components,
                              reason: String(entry.reason.prefix(reasonLimit)))
        }
        return Array(valid.prefix(limit))
    }

    private static func hasControls(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    /// Nil for anything but "." or a plain relative path. It splits on bytes, as the disk does.
    private static func components(of path: String) -> [String]? {
        if path == "." { return [] }
        guard !hasControls(path) else { return nil }
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        return parts.contains { $0.isEmpty || $0 == "." || $0 == ".." } ? nil : parts
    }
}
