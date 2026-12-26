import Foundation
import Testing
@testable import DiskEngine

/// The same numbers on every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Changes a tree at random and reports the folders as FSEvents does: both parents for a clone and
/// for a write through a hard link, only the new entry's parent for a new hard link, the parent for
/// a rename or chmod. Small files are never hard linked or cloned, which are accepted gaps.
private struct Mutator {
    let fx: Fixture
    var random = Seeded(state: 20_261_226)
    var reported: Set<String> = []
    private var counter = 0

    init(_ fx: Fixture) { self.fx = fx }

    private let files = FileManager.default

    private func entries(folders: Bool) -> [String] {
        var out: [String] = []
        var queue = [""]
        while let folder = queue.popLast() {
            let names = (try? files.contentsOfDirectory(atPath: fx.path(folder))) ?? []
            for name in names.sorted() {
                let path = folder.isEmpty ? name : folder + "/" + name
                var info = stat()
                guard lstat(fx.path(path), &info) == 0 else { continue }
                let isFolder = info.st_mode & S_IFMT == S_IFDIR
                if isFolder == folders && info.st_mode & S_IFMT != S_IFLNK { out.append(path) }
                if isFolder { queue.append(path) }
            }
        }
        return out.sorted()
    }

    private mutating func pick(_ list: [String]) -> String? { list.randomElement(using: &random) }
    private mutating func folder() -> String { pick([""] + entries(folders: true)) ?? "" }
    private mutating func name() -> String {
        counter += 1
        return ["n", "target", "node_modules", "build", "c"][Int.random(in: 0..<5, using: &random)] + "\(counter)"
    }
    private mutating func size() -> Int {
        [10, 5000, 200_000, 999_999, 1_000_000, 1_600_000][Int.random(in: 0..<6, using: &random)]
    }
    private func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
    private func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    private mutating func report(_ folders: String...) { reported.formUnion(folders) }

    private func inode(_ path: String) -> (UInt64, Int) {
        var info = stat()
        lstat(fx.path(path), &info)
        return (info.st_ino, Int(info.st_size))
    }

    /// Every folder that has a name of this file.
    private func names(of path: String) -> [String] {
        let wanted = inode(path).0
        return entries(folders: false).filter { inode($0).0 == wanted }
    }

    private func isOpen(_ path: String) -> Bool { access(fx.path(path), R_OK | W_OK | X_OK) == 0 }

    /// A folder with a locked one inside cannot be removed.
    private func isRemovable(_ path: String) -> Bool {
        isOpen(path) && entries(folders: true).filter { $0.hasPrefix(path + "/") }.allSatisfy(isOpen)
    }

    mutating func step() throws {
        let kind = Int.random(in: 0..<13, using: &random)
        let target = folder()
        guard isOpen(target) else { return }
        switch kind {
        case 0, 1:
            try fx.file(join(target, name()), size: size())
            report(target)
        case 2, 3:
            guard let path = pick(entries(folders: false)), inode(path).1 < 3_000_000 else { return }
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: fx.path(path)))
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(repeating: 1, count: size()))
            try handle.close()
            for other in names(of: path) { report(parent(other)) }
        case 4:
            guard let path = pick(entries(folders: false)) else { return }
            try files.removeItem(atPath: fx.path(path))
            report(parent(path))
        case 5:
            guard let path = pick(entries(folders: true)), path.contains("/") || counter % 3 == 0,
                  isRemovable(path) else { return }
            try files.removeItem(atPath: fx.path(path))
            report(parent(path))
        case 6:
            let folders = Bool.random(using: &random)
            guard let path = pick(entries(folders: folders)), !(target + "/").hasPrefix(path + "/"),
                  isOpen(parent(path)) else { return }
            try files.moveItem(atPath: fx.path(path), toPath: fx.path(join(target, name())))
            report(parent(path), target)
        case 7:
            // A folder is replaced by one of the same name.
            guard let path = pick(entries(folders: true)), isRemovable(path) else { return }
            try files.removeItem(atPath: fx.path(path))
            try fx.file(path + "/new", size: size())
            report(parent(path), path)
        case 8:
            // Only big files, as the other name of a small one is not searched for.
            let big = entries(folders: false).filter { inode($0).1 >= 1_000_000 }
            guard let path = pick(big) else { return }
            let new = join(target, name())
            if Bool.random(using: &random) {
                guard link(fx.path(path), fx.path(new)) == 0 else { return }
                report(target)
            } else {
                guard clonefile(fx.path(path), fx.path(new), 0) == 0 else { return }
                report(target, parent(path))
            }
        case 9:
            guard let path = pick(entries(folders: true)) else { return }
            var info = stat()
            lstat(fx.path(path), &info)
            chmod(fx.path(path), info.st_mode & 0o777 == 0o755 ? 0 : 0o755)
            report(parent(path))
        case 10:
            let tree = join(target, name())
            try fx.file(tree + "/package.json", size: 100)
            try fx.file(tree + "/node_modules/x/y", size: size())
            report(target, tree, tree + "/node_modules", tree + "/node_modules/x")
        case 11:
            guard symlink("/usr", fx.path(join(target, name()))) == 0 else { return }
            report(target)
        default:
            // Renamed away, written into and renamed back.
            guard let path = pick(entries(folders: true)), isOpen(path), isOpen(parent(path)) else { return }
            let away = join(parent(path), name())
            try files.moveItem(atPath: fx.path(path), toPath: fx.path(away))
            try fx.file(away + "/while-away", size: size())
            try files.moveItem(atPath: fx.path(away), toPath: fx.path(path))
            report(parent(path), away)
        }
    }
}

@Suite struct RescanRandomTests {
    @Test func chainedRescansEqualFullScans() async throws {
        let fx = try Fixture()
        for folder in ["a/b/c", "a/d", "e/f/g", "h", "i/j"] {
            try fx.file(folder + "/small", size: 3000)
            try fx.file(folder + "/big", size: 1_200_000)
        }
        var mutator = Mutator(fx)
        var snapshot = try await fx.scan()
        var fast = 0
        for batch in 0..<60 {
            mutator.reported = []
            for _ in 0..<5 { try mutator.step() }
            snapshot = try await rescan(snapshot, changes(fx, Array(mutator.reported)))
            // A name inside a locked folder cannot be seen, so its bytes are only doubted.
            #expect(snapshot.uncertainBytes == 0 || snapshot.unreadableCount > 0, "batch \(batch)")
            fast += snapshot.isFastRescan ? 1 : 0
            try await expectEqualsFull(snapshot, fx, "batch \(batch) \(mutator.reported.sorted())")
            if outline(snapshot) != outline(try await fx.scan()) { break }
        }
        #expect(fast > 50)
    }
}
