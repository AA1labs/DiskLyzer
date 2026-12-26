// Ported from Leech (MIT, Copyright (c) 2026 Cyril Tovena).
import Foundation

/// Lets tests watch and slow down a scan.
struct ScanHooks: Sendable {
    var interval: Duration = .milliseconds(300)
    var stallAfter: Duration = .seconds(5)
    var willList: (@Sendable (String) -> Void)?
    var didStop: (@Sendable () -> Void)?
}

public struct DiskScanner: Sendable {
    let workers: Int
    let protected: ProtectedPaths?
    var environment = ScanEnvironment()
    var hooks = ScanHooks()

    /// More than 8 workers wait for each other in the file system instead of reading.
    public init(workers: Int = 8) {
        self.workers = min(max(workers, 1), 8)
        protected = nil
    }

    init(workers: Int = 8, protected: ProtectedPaths) {
        self.workers = min(max(workers, 1), 8)
        self.protected = protected
    }

    /// Partial updates while the disk is read, then one with `isComplete`. Ending the iteration
    /// stops the scan.
    public func scan(root: URL, control: ScanControl? = nil) -> AsyncThrowingStream<ScanUpdate, Error> {
        let (workers, protected, hooks, environment) = (workers, protected, hooks, environment)
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let session = ScanSession(hooks: hooks, control: control ?? ScanControl())
            continuation.onTermination = { _ in session.stop() }
            control?.attach { [weak session] in session?.skipWaiting() }
            let thread = Thread {
                do {
                    let start = try Root(root)
                    let builder = TreeBuilder(
                        rootPath: start.path, protected: protected ?? .system(scanning: start.path), identity: start.identity,
                        origin: environment.origin(of: start.identity.device))
                    if let result = session.run(
                        builder, root: start.path, workers: workers, send: { continuation.yield($0) }) {
                        continuation.yield(result)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                hooks.didStop?()
            }
            thread.start()
        }
    }
}

/// The checked starting folder, with symlinks resolved.
struct Root {
    let path: String
    let identity: FileIdentity

    init(_ url: URL) throws {
        guard let real = realpath(url.path, nil) else { throw ScanError.notAFolder(url.path) }
        defer { free(real) }
        path = String(cString: real)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw ScanError.notAFolder(url.path)
        }
        identity = FileIdentity(device: info.st_dev, inode: info.st_ino)
        guard let folder = opendir(path) else { throw ScanError.unreadableRoot(url.path) }
        closedir(folder)
    }
}
