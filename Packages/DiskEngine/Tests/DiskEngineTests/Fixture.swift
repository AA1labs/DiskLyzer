import Foundation
import Testing
@testable import DiskEngine

/// A temporary folder owned by one test. Everything the tests create or remove is inside it.
final class Fixture: @unchecked Sendable {
    let root: String

    init() throws {
        let base = FileManager.default.temporaryDirectory.path
        let dir = base + "/diskengine-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let real = realpath(dir, nil) else { throw POSIXError(.ENOENT) }
        defer { free(real) }
        root = String(cString: real)
    }

    deinit {
        unlock(root)
        try? FileManager.default.removeItem(atPath: root)
    }

    private func unlock(_ path: String) {
        chflags(path, 0)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
        chmod(path, 0o755)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            unlock(path + "/" + name)
        }
    }

    func path(_ relative: String) -> String { relative.isEmpty ? root : root + "/" + relative }

    @discardableResult
    func folder(_ relative: String) throws -> String {
        try FileManager.default.createDirectory(atPath: path(relative), withIntermediateDirectories: true)
        return path(relative)
    }

    @discardableResult
    func file(_ relative: String, size: Int = 1) throws -> String {
        let full = path(relative)
        try FileManager.default.createDirectory(
            atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var data = Data(count: size)
        data.withUnsafeMutableBytes { if let base = $0.baseAddress { arc4random_buf(base, size) } }
        try data.write(to: URL(fileURLWithPath: full))
        return full
    }

    func write(_ relative: String, _ text: String) throws {
        try file(relative, size: 0)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path(relative)))
    }

    func scan(_ relative: String = "", protected: ProtectedPaths = .none) async throws -> DiskSnapshot {
        try await lastSnapshot(DiskScanner(workers: 4, protected: protected), path(relative))
    }
}

func lastSnapshot(_ scanner: DiskScanner, _ path: String) async throws -> DiskSnapshot {
    var last: ScanUpdate?
    for try await update in scanner.scan(root: URL(fileURLWithPath: path)) { last = update }
    let update = try #require(last)
    #expect(update.isComplete)
    return update.snapshot
}

extension ProtectedPaths {
    static var none: ProtectedPaths { ProtectedPaths(subtrees: [], exact: []) }
}

extension DiskSnapshot {
    /// The node at a `/` separated path below the root.
    func node(_ relative: String) -> NodeInfo? {
        var current: NodeInfo? = info(0)
        for part in pathComponents(relative) {
            current = current.flatMap { node in children(of: node.id).first { $0.name.utf8.elementsEqual(part.utf8) } }
        }
        return current
    }
}
