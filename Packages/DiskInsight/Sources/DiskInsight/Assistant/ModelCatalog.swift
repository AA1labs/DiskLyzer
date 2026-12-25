import Foundation

/// What may be passed to a CLI as the name of a model.
public enum ModelName {
    /// The Claude CLI's own names, each meaning the latest model of its kind.
    public static let claudeAliases = ["fable", "opus", "sonnet", "haiku"]

    private static let maxLength = 64
    private static let marks = Set("._:/-".utf8)

    /// A letter or digit first, so that a name is never read as an option.
    public static func isValid(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maxLength, isPlain(first) else { return false }
        return bytes.allSatisfy { isPlain($0) || marks.contains($0) }
    }

    private static func isPlain(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"): true
        default: false
        }
    }
}

/// The models Codex offers, as its own cache lists them. The file is outside data, read as far as it
/// makes sense, and nothing else in the Codex folder is read.
public enum CodexModels {
    static let maxBytes = 1_000_000

    public static func file(home: URL) -> URL {
        home.appendingPathComponent(".codex/models_cache.json")
    }

    /// Blocks while it reads, so it is called off the main thread.
    public static func read(_ url: URL) -> [String] {
        guard let data = contents(url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["models"] as? [Any] else { return [] }
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let model = entry as? [String: Any], model["visibility"] as? String == "list",
                  let slug = model["slug"] as? String, ModelName.isValid(slug),
                  seen.insert(slug).inserted else { return nil }
            return slug
        }
    }

    private static func contents(_ url: URL) -> Data? {
        // Only a plain file, as opening a pipe could wait for ever.
        guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else { return nil }
        return data
    }
}
