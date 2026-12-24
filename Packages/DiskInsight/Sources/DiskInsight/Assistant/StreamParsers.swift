import Foundation

enum ParsedOutput: Equatable {
    case text(String)
    /// The CLI reported a complete answer.
    case completed
    /// An error the CLI may recover from.
    case warning(String)
    case failure(String)
}

/// Reads one JSON line at a time. Malformed and unknown lines are ignored.
struct StreamParser {
    let provider: Provider
    private var hasText = false

    init(provider: Provider) {
        self.provider = provider
    }

    mutating func parse(_ line: String) -> [ParsedOutput] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = object["type"] as? String else { return [] }
        return provider == .claude ? claude(type, object) : codex(type, object)
    }

    private mutating func claude(_ type: String, _ object: [String: Any]) -> [ParsedOutput] {
        switch type {
        case "stream_event":
            return claudeStream(object["event"] as? [String: Any] ?? [:])
        case "result":
            let result = object["result"] as? String
            if object["is_error"] as? Bool == true {
                return [.failure(result ?? object["subtype"] as? String ?? "unknown error")]
            }
            // Only used when no deltas arrived, so text is never repeated.
            let fallback = hasText ? [] : text(result ?? "")
            return fallback + [.completed]
        default:
            // The full `assistant` message repeats the deltas.
            return []
        }
    }

    private mutating func claudeStream(_ event: [String: Any]) -> [ParsedOutput] {
        switch event["type"] as? String {
        case "content_block_start":
            // Keeps separate messages apart, for example before and after reading files.
            let isText = (event["content_block"] as? [String: Any])?["type"] as? String == "text"
            return isText && hasText ? [.text("\n\n")] : []
        case "content_block_delta":
            let delta = event["delta"] as? [String: Any]
            guard delta?["type"] as? String == "text_delta" else { return [] }
            return text(delta?["text"] as? String ?? "")
        default:
            return []
        }
    }

    private mutating func codex(_ type: String, _ object: [String: Any]) -> [ParsedOutput] {
        switch type {
        case "item.completed":
            let item = object["item"] as? [String: Any]
            let kind = item?["type"] as? String ?? item?["item_type"] as? String
            guard kind == "agent_message" || kind == "assistant_message",
                  let message = item?["text"] as? String else { return [] }
            return text(hasText ? "\n\n" + message : message)
        case "turn.completed":
            return [.completed]
        case "turn.failed":
            let error = object["error"] as? [String: Any]
            return [.failure(error?["message"] as? String ?? "unknown error")]
        case "error":
            return [.warning(object["message"] as? String ?? "unknown error")]
        default:
            return []
        }
    }

    private mutating func text(_ value: String) -> [ParsedOutput] {
        guard !value.isEmpty else { return [] }
        hasText = true
        return [.text(value)]
    }
}
