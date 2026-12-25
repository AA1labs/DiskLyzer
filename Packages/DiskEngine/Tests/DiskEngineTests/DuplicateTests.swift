import Foundation
import Synchronization
import Testing
@testable import DiskEngine

private let size = 1_500_000

private func bytes(_ count: Int = size) -> Data {
    var data = Data(count: count)
    data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, count) }
    return data
}

private func put(_ fx: Fixture, _ path: String, _ data: Data) throws {
    try fx.file(path, size: 0)
    try data.write(to: URL(fileURLWithPath: fx.path(path)))
}

private struct Run {
    var groups: [DuplicateGroup] = []
    var report: DuplicateReport?
    var progress: [DuplicateProgress] = []
}

private func find(_ snap: DiskSnapshot, scope: NodeID = 0,
                  finder: DuplicateFinder = DuplicateFinder()) async -> Run {
    var run = Run()
    for await event in finder.find(in: snap, scope: scope) {
        switch event {
        case .group(let group): run.groups.append(group)
        case .finished(let report): run.report = report
        case .progress(let progress): run.progress.append(progress)
        }
    }
    return run
}

private func names(_ group: DuplicateGroup) -> [String] {
    group.files.map { ($0.path as NSString).lastPathComponent }.sorted()
}

@Suite struct DuplicateTests {
    @Test func identicalFilesAreGroupedLargestFirst() async throws {
        let fx = try Fixture()
        let small = bytes(), big = bytes(3_000_000)
        try put(fx, "a/s1", small)
        try put(fx, "b/s2", small)
        try put(fx, "a/b1", big)
        try put(fx, "b/b2", big)
        try put(fx, "b/b3", big)
        try put(fx, "alone", bytes())
        let run = await find(try await fx.scan())
        let report = try #require(run.report)
        #expect(report.groups.map(names) == [["b1", "b2", "b3"], ["s1", "s2"]])
        #expect(run.groups.count == 2)
        let top = report.groups[0]
        #expect(top.size == 3_000_000)
        #expect(top.reclaimableBytes >= 6_000_000 && top.reclaimableBytes < 6_100_000)
        #expect(!top.isUpperBound)
        #expect(top.files.allSatisfy { $0.modified.timeIntervalSince1970 > 0 })
        #expect(!run.progress.isEmpty)
    }

    @Test func sameSizeAndEndsButDifferentMiddleIsNotADuplicate() async throws {
        let fx = try Fixture()
        var one = bytes()
        try put(fx, "one", one)
        one[size / 2] ^= 0xFF
        try put(fx, "two", one)
        let run = await find(try await fx.scan())
        #expect(try #require(run.report).groups.isEmpty)
    }

    @Test func hardLinksAreOneFile() async throws {
        let fx = try Fixture()
        let data = bytes()
        try put(fx, "one", data)
        #expect(link(fx.path("one"), fx.path("one-again")) == 0)
        let linkedOnly = await find(try await fx.scan())
        #expect(linkedOnly.report?.groups.isEmpty == true)
        try put(fx, "copy", data)
        let group = try #require(await find(try await fx.scan()).report?.groups.first)
        #expect(group.files.count == 2)
        #expect(group.isUpperBound)
        // The linked name frees nothing, so only the plain copy counts.
        #expect(group.reclaimableBytes < 1_600_000)
    }

    @Test func clonesFreeNothing() async throws {
        let fx = try Fixture()
        try put(fx, "one", bytes())
        #expect(clonefile(fx.path("one"), fx.path("two"), 0) == 0)
        let group = try #require(await find(try await fx.scan()).report?.groups.first)
        #expect(group.files.count == 2)
        #expect(group.isUpperBound)
        #expect(group.files.allSatisfy { $0.sharesStorage })
        #expect(group.reclaimableBytes == 0)
    }

    @Test func symlinksAreNeverFollowed() async throws {
        let fx = try Fixture()
        let data = bytes()
        try put(fx, "in/one", data)
        try put(fx, "in/two", data)
        try put(fx, "out/target", data)
        let snap = try await fx.scan("in")
        #expect(unlink(fx.path("in/two")) == 0)
        #expect(symlink(fx.path("out/target"), fx.path("in/two")) == 0)
        let report = try #require(await find(snap).report)
        #expect(report.groups.isEmpty)
        #expect(report.skipped.changed == 1)
    }

    @Test func aLinkedParentFolderIsNotFollowed() async throws {
        let fx = try Fixture()
        let data = bytes()
        try put(fx, "a/one", data)
        try put(fx, "b/two", data)
        let snap = try await fx.scan()
        #expect(rename(fx.path("b"), fx.path("c")) == 0)
        #expect(symlink(fx.path("c"), fx.path("b")) == 0)
        let report = try #require(await find(snap).report)
        #expect(report.groups.isEmpty)
        #expect(report.skipped.changed + report.skipped.unreadable == 1)
    }

    @Test func changedAndUnreadableFilesAreCounted() async throws {
        let fx = try Fixture()
        let data = bytes()
        for name in ["one", "two", "grown", "locked"] { try put(fx, name, data) }
        let snap = try await fx.scan()
        try put(fx, "grown", bytes(2_000_000))
        #expect(chmod(fx.path("locked"), 0) == 0)
        let report = try #require(await find(snap).report)
        #expect(report.groups.map(names) == [["one", "two"]])
        #expect(report.skipped.changed == 1)
        #expect(report.skipped.unreadable == 1)
    }

    @Test func onlyTheScopeIsSearched() async throws {
        let fx = try Fixture()
        let data = bytes()
        try put(fx, "a/one", data)
        try put(fx, "b/two", data)
        let snap = try await fx.scan()
        let a = try #require(snap.node("a")).id
        #expect(await find(snap, scope: a).report?.groups.isEmpty == true)
    }

    @Test func cancellingStopsTheReading() async throws {
        let fx = try Fixture()
        let data = bytes()
        for i in 0..<4 { try put(fx, "f\(i)", data) }
        let snap = try await fx.scan()
        let opened = Mutex(0)
        var finder = DuplicateFinder()
        finder.willOpen = { _ in
            opened.withLock { $0 += 1 }
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let run = await find(snap, finder: finder)
        #expect(run.report == nil)
        #expect(run.groups.isEmpty)
        #expect(opened.withLock { $0 } == 1)
    }

    @Test func exclusionsLeaveOnlyOrdinaryFiles() async throws {
        let fx = try Fixture()
        let data = bytes()
        let excluded = ["App.app/Contents/x", "repo/sub/x", "p/node_modules/x", "Library/x",
                        "Xcode/DerivedData/x", "prot/x", ".Trash/x", ".npm/_cacache/x"]
        for path in excluded + ["ok/one", "ok/two"] { try put(fx, path, data) }
        try fx.folder("repo/.git")
        let snap = try await fx.scan(protected: ProtectedPaths(subtrees: [fx.path("prot")], exact: []))
        let report = try #require(await find(snap).report)
        #expect(report.groups.map(names) == [["one", "two"]])
        #expect(report.skipped.excluded == excluded.count)
        let exclusions = DuplicateExclusions(snap)
        func reason(_ path: String) -> DuplicateExclusion? {
            snap.node(path).flatMap { exclusions.reason(for: $0.id) }
        }
        #expect(reason("App.app/Contents/x") == .package)
        #expect(reason("repo/sub/x") == .gitCheckout)
        #expect(reason("p/node_modules/x") == .nodeModules)
        #expect(reason("Library/x") == .systemFolder)
        #expect(reason("Xcode/DerivedData/x") == .safeCache)
        #expect(reason("prot/x") == .protected)
        #expect(reason(".Trash/x") == .trash)
        #expect(reason(".npm/_cacache/x") == .safeCache)
        #expect(reason("ok/one") == nil)
    }

    @Test func exclusionsSeeAboveTheScannedFolder() async throws {
        let fx = try Fixture()
        for path in ["repo/inner/x", "T.app/inner/x"] { try put(fx, path, bytes()) }
        try fx.folder("repo/.git")
        for (root, expected) in [("repo/inner", DuplicateExclusion.gitCheckout), ("T.app/inner", .package)] {
            let snap = try await fx.scan(root)
            let id = try #require(snap.node("x")).id
            #expect(DuplicateExclusions(snap).reason(for: id) == expected)
        }
    }

    @Test func cloudOnlyFilesAreNeverRead() {
        #expect(!FileProbe.mayRead(flags: 0x4000_0000))
        #expect(!FileProbe.mayRead(flags: 0x4000_0000 | UInt32(UF_HIDDEN)))
        #expect(FileProbe.mayRead(flags: 0))
        #expect(FileProbe.mayRead(flags: UInt32(UF_COMPRESSED)))
    }

    @Test func aSelectionMustLeaveACopy() async throws {
        let fx = try Fixture()
        let data = bytes()
        for name in ["a", "b", "c"] { try put(fx, name, data) }
        let group = try #require(await find(try await fx.scan()).report?.groups.first)
        let ids = group.files.map(\.id)
        #expect(throws: Never.self) { try group.checkSelection([ids[0], ids[1]]) }
        #expect(throws: DuplicateRefusal.noCopyLeft) { try group.checkSelection(Set(ids)) }
        #expect(throws: DuplicateRefusal.notInGroup) { try group.checkSelection([ids[0], 9999]) }
    }

    @Test func removalIsVerifiedAgainstAKeptCopy() async throws {
        let fx = try Fixture()
        let data = bytes()
        for name in ["a", "b", "c"] { try put(fx, name, data) }
        let group = try #require(await find(try await fx.scan()).report?.groups.first)
        let chosen: Set<NodeID> = [group.files[0].id]
        try await group.verifyRemoval(of: chosen)
        await #expect(throws: DuplicateRefusal.noCopyLeft) {
            try await group.verifyRemoval(of: Set(group.files.map(\.id)))
        }
        // One kept copy is enough.
        #expect(unlink(group.files[1].path) == 0)
        try await group.verifyRemoval(of: chosen)
        // Same size and time, other bytes.
        var other = data
        other[size / 2] ^= 0xFF
        try rewrite(group.files[2], with: other)
        await #expect(throws: DuplicateRefusal.noVerifiedCopy) { try await group.verifyRemoval(of: chosen) }
        try rewrite(group.files[2], with: data)
        try rewrite(group.files[0], with: other)
        await #expect(throws: DuplicateRefusal.chosenChanged) { try await group.verifyRemoval(of: chosen) }
    }

    /// Changes the contents in place and puts the old modification time back.
    private func rewrite(_ file: DuplicateFile, with data: Data) throws {
        var info = stat()
        try #require(lstat(file.path, &info) == 0)
        let handle = try #require(FileHandle(forWritingAtPath: file.path))
        try handle.write(contentsOf: data)
        try handle.close()
        var times = [info.st_atimespec, info.st_mtimespec]
        try #require(utimensat(AT_FDCWD, file.path, &times, 0) == 0)
    }
}
