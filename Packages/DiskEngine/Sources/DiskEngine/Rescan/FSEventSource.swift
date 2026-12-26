import CoreServices
import Foundation
import Synchronization

/// The stream holds this, so that no callback can arrive at something already freed.
private final class Receiver {
    let handler: @Sendable ([FileEvent]) -> Void
    init(_ handler: @escaping @Sendable ([FileEvent]) -> Void) { self.handler = handler }
}

private let receive: FSEventStreamCallback = { _, info, count, paths, flags, _ in
    guard let info else { return }
    let names = paths.assumingMemoryBound(to: UnsafeMutablePointer<CChar>.self)
    let events = (0..<count).map { index in
        FileEvent(path: Array(UnsafeBufferPointer(start: names[index], count: strlen(names[index]))
            .lazy.map { UInt8(bitPattern: $0) }), flags: flags[index])
    }
    Unmanaged<Receiver>.fromOpaque(info).takeUnretainedValue().handler(events)
}

/// One `FSEventStream` on its own serial queue.
final class FSEventSource: EventSource {
    private struct Stream: @unchecked Sendable {
        let ref: FSEventStreamRef
    }

    private let queue = DispatchQueue(label: "DiskEngine.events", qos: .utility)
    private let stream = Mutex<Stream?>(nil)

    func start(root: String, since: UInt64, handler: @escaping @Sendable ([FileEvent]) -> Void) -> Bool {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passRetained(Receiver(handler)).toOpaque(), retain: nil,
            release: { info in info.map { Unmanaged<Receiver>.fromOpaque($0).release() } }, copyDescription: nil)
        guard let ref = FSEventStreamCreate(
            nil, receive, &context, [root] as CFArray, since, 2.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)) else {
            Unmanaged<Receiver>.fromOpaque(context.info!).release()
            return false
        }
        FSEventStreamSetDispatchQueue(ref, queue)
        guard FSEventStreamStart(ref) else {
            FSEventStreamInvalidate(ref)
            FSEventStreamRelease(ref)
            return false
        }
        let made = Stream(ref: ref)
        stream.withLock { $0 = made }
        return true
    }

    func flush() {
        stream.withLock { stream in
            if let stream { FSEventStreamFlushSync(stream.ref) }
        }
    }

    func stop() {
        stream.withLock { stream in
            guard let ref = stream?.ref else { return }
            FSEventStreamStop(ref)
            FSEventStreamInvalidate(ref)
            FSEventStreamRelease(ref)
            stream = nil
        }
    }

    deinit { stop() }
}
