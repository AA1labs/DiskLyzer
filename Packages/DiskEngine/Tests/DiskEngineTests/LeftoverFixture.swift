import Foundation
import Synchronization
@testable import DiskEngine

/// Stands in for Launch Services and Spotlight.
final class FakeRegistry: AppRegistry {
    private struct State {
        var launch: [String: [String]] = [:]
        var indexed: [RegisteredApp]? = []
    }

    private let state = Mutex(State())

    func register(_ id: String, at path: String) { state.withLock { $0.launch[id.lowercased(), default: []] += [path] } }
    func index(_ id: String, at path: String) {
        state.withLock { $0.indexed?.append(RegisteredApp(identifier: id, path: path)) }
    }
    func failIndex() { state.withLock { $0.indexed = nil } }
    func paths(for identifier: String) -> [String] { state.withLock { $0.launch[identifier.lowercased()] ?? [] } }
    func indexedApps() -> [RegisteredApp]? { state.withLock { $0.indexed } }
}

/// A made-up Mac with some installed apps and files in the user's library.
final class LeftoverMac: Sendable {
    let mac: AppFixture
    let registry = FakeRegistry()
    private let open = Mutex<[String]>([])
    private let drives = Mutex<[String]>([])

    init() throws { mac = try AppFixture() }

    var fx: Fixture { mac.fx }
    func run(_ ids: [String]) { open.withLock { $0 = ids } }
    func mount(_ path: String) { drives.withLock { $0.append(path) } }

    func finder(protected: ProtectedPaths = .none) -> LeftoverFinder {
        let sources = LeftoverSources(
            roots: mac.roots, registry: registry,
            running: { [self] in open.withLock { $0.map { RunningProcess(bundleIdentifier: $0, path: nil) } } },
            volumes: { [self] in drives.withLock { $0 } }, pluginFolders: [fx.path("Home/Library/PreferencePanes")],
            metadata: mac.metadata)
        return LeftoverFinder(sources: sources, cleaner: cleaner, protected: protected)
    }

    var cleaner: Cleaner {
        Cleaner(trash: { [self] url in
            guard url.path.hasPrefix(fx.root + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = URL(fileURLWithPath: fx.path("Trash/\(UUID().uuidString)-\(url.lastPathComponent)"))
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
    }
}

struct Swept {
    var items: [FoundItem] = []
    var notes: [String] = []
    var unreadable: [String] = []
    var plainNames = 0
    var last: SweepProgress?

    var identifiers: Set<String> { Set(items.compactMap(\.identifier)) }
    func item(_ path: String) -> FoundItem? { items.first { $0.path == path } }
}

func swept(_ events: AsyncStream<SweepEvent>) async -> Swept {
    var result = Swept()
    for await event in events {
        switch event {
        case .found(let item): result.items.append(item)
        case .note(let text): result.notes.append(text)
        case .unreadable(let folder): result.unreadable.append(folder)
        case .plainNames(let count): result.plainNames = count
        case .progress(let now): result.last = now
        }
    }
    return result
}
