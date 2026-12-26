import Foundation

/// Why Finder did not do it, in plain words.
public enum FinderError: Error, LocalizedError, Equatable {
    case cancelled, notAllowed, timedOut, notRunning
    case other(Int)

    public init(code: Int) {
        self = switch code {
        case -128: .cancelled
        case -1743: .notAllowed
        case -1712: .timedOut
        case -600: .notRunning
        default: .other(code)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .cancelled: "You cancelled the password."
        case .notAllowed:
            "DiskLyzer may not control Finder. Allow it in System Settings > Privacy & Security > Automation."
        case .timedOut: "Finder did not answer."
        case .notRunning: "Finder is not running."
        case .other(let code): "Finder could not do it (error \(code))."
        }
    }
}

/// The Apple events sent to Finder. File URLs travel as data, so no name is ever read as a script.
enum FinderEvent {
    /// Long, as the user may be typing a password.
    private static let timeout: TimeInterval = 600

    static func delete(_ urls: [URL]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, url) in urls.enumerated() {
            list.insert(NSAppleEventDescriptor(fileURL: url), at: index + 1)
        }
        let event = event("core", "delo")
        event.setParam(list, forKeyword: fourCC("----"))
        return event
    }

    static func move(_ url: URL, into folder: URL) -> NSAppleEventDescriptor {
        let event = event("core", "move")
        event.setParam(NSAppleEventDescriptor(fileURL: url), forKeyword: fourCC("----"))
        event.setParam(NSAppleEventDescriptor(fileURL: folder), forKeyword: fourCC("insh"))
        return event
    }

    static func empty() -> NSAppleEventDescriptor { event("fndr", "empt") }

    private static func event(_ group: String, _ id: String) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(
            eventClass: fourCC(group), eventID: fourCC(id),
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"),
            returnID: -1, transactionID: 0)
    }

    /// Sends it and waits for the reply, on a thread of its own: the wait can last minutes.
    static func send(_ make: @escaping @Sendable () -> NSAppleEventDescriptor) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            Thread.detachNewThread {
                do {
                    let reply = try make().sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
                    try check(reply)
                    continuation.resume()
                } catch let error as FinderError {
                    continuation.resume(throwing: error)
                } catch {
                    continuation.resume(throwing: FinderError(code: (error as NSError).code))
                }
            }
        }
    }

    /// Finder can answer with an error number instead of failing to answer.
    static func check(_ reply: NSAppleEventDescriptor) throws {
        let code = reply.paramDescriptor(forKeyword: fourCC("errn"))?.int32Value ?? 0
        if code != 0 { throw FinderError(code: Int(code)) }
    }
}

/// The four letters an Apple event names things with.
func fourCC(_ letters: String) -> FourCharCode {
    letters.utf8.reduce(0) { $0 << 8 + FourCharCode($1) }
}
