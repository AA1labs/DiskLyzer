import Darwin
import Foundation
import Synchronization

final class CancelFlag: Sendable {
    private let flag = Mutex(false)
    var isSet: Bool { flag.withLock { $0 } }
    func set() { flag.withLock { $0 = true } }
}

final class RunningCLIs: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add(_ change: Int) { value.withLock { $0 += change } }
}

struct CLIOutcome {
    enum End: Equatable { case exited(Int32), signalled(Int32), timedOut, cancelled }

    let end: End
    /// The last part of standard error.
    let errorText: String
}

/// Runs one CLI on the calling thread, serving all three streams with `poll` so that none can block another.
struct CLIProcess {
    private static let errorLimit = 64 * 1024
    private static let drainPeriod = Duration.seconds(1)

    let child: ChildProcess
    let idleTimeout: Duration
    let cancel: CancelFlag

    private var pending: Data
    private var line = Data()
    private var errorData = Data()
    private var openInput: Int32?
    private var openOutputs: [Int32]

    init(child: ChildProcess, input: Data, idleTimeout: Duration, cancel: CancelFlag) {
        self.child = child
        self.idleTimeout = idleTimeout
        self.cancel = cancel
        pending = input
        openInput = child.input
        openOutputs = [child.output, child.errors]
    }

    mutating func run(onLine: (String) -> Void) -> CLIOutcome {
        let clock = ContinuousClock()
        var lastActivity = clock.now
        var exitSeen: ContinuousClock.Instant?
        var stopped: CLIOutcome.End?
        while true {
            if cancel.isSet { stopped = .cancelled; break }
            if pump(onLine: onLine) { lastActivity = clock.now }
            if exitSeen == nil && child.hasExited { exitSeen = clock.now }
            if let exitSeen {
                // A helper that outlives the CLI may hold the streams open.
                if openOutputs.isEmpty || clock.now - exitSeen > Self.drainPeriod { break }
            } else if clock.now - lastActivity > idleTimeout {
                stopped = .timedOut
                break
            }
        }
        if !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
        closeInput()
        openOutputs.forEach { _ = close($0) }
        let status = child.finish(graceful: stopped != nil)
        let signal = status & 0x7f
        let end = stopped ?? (signal == 0 ? .exited((status >> 8) & 0xff) : .signalled(signal))
        return CLIOutcome(end: end, errorText: String(decoding: errorData, as: UTF8.self))
    }

    /// Waits briefly for the streams and serves those that are ready. True if the child produced output.
    private mutating func pump(onLine: (String) -> Void) -> Bool {
        var polls = openOutputs.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        if let openInput { polls.append(pollfd(fd: openInput, events: Int16(POLLOUT), revents: 0)) }
        // The short wait also bounds how late cancellation and exit are noticed.
        guard poll(&polls, nfds_t(polls.count), 50) > 0 else { return false }
        var produced = false
        for entry in polls where entry.revents != 0 {
            if entry.fd == openInput {
                writeInput()
            } else if read(from: entry.fd, onLine: onLine) {
                produced = true
            }
        }
        return produced
    }

    private mutating func writeInput() {
        guard let descriptor = openInput else { return }
        let written = pending.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        if written > 0 { pending = Data(pending.dropFirst(written)) }
        let failed = written < 0 && errno != EAGAIN && errno != EINTR
        if pending.isEmpty || failed { closeInput() }
    }

    private mutating func closeInput() {
        if let openInput { close(openInput) }
        openInput = nil
    }

    private mutating func read(from descriptor: Int32, onLine: (String) -> Void) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return false }
        guard count > 0 else {
            close(descriptor)
            openOutputs.removeAll { $0 == descriptor }
            return false
        }
        let data = buffer[..<count]
        if descriptor == child.errors {
            errorData.append(contentsOf: data)
            if errorData.count > Self.errorLimit { errorData = Data(errorData.suffix(Self.errorLimit)) }
        } else {
            split(data, onLine: onLine)
        }
        return true
    }

    private mutating func split(_ data: ArraySlice<UInt8>, onLine: (String) -> Void) {
        var rest = data
        while let newline = rest.firstIndex(of: UInt8(ascii: "\n")) {
            line.append(contentsOf: rest[..<newline])
            onLine(String(decoding: line, as: UTF8.self))
            line.removeAll(keepingCapacity: true)
            rest = rest[(newline + 1)...]
        }
        line.append(contentsOf: rest)
    }
}
