import Foundation
import Synchronization
import Testing
@testable import DiskEngine

@Suite struct ScannerTests {
    @Test func totalMatchesDuAndSizesDecideNodes() async throws {
        let fx = try Fixture()
        try fx.file("a/big.bin", size: 2_000_000)
        try fx.file("a/small.bin", size: 10_000)
        try fx.file("b/c/other.bin", size: 300_000)
        let snap = try await fx.scan()

        let du = Process()
        du.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        du.arguments = ["-sk", fx.root]
        let pipe = Pipe()
        du.standardOutput = pipe
        try du.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        du.waitUntilExit()
        let kib = try #require(UInt64(out.split(separator: "\t").first ?? ""))
        let total = try #require(snap.info(0)).bytes
        #expect(abs(Int64(total) - Int64(kib * 1024)) <= 6 * 4096)

        let a = try #require(snap.node("a"))
        #expect(snap.node("a/big.bin")?.kind == .file)
        #expect(snap.node("a/small.bin") == nil)
        #expect(snap.looseBytes(of: a.id) >= 10_000)
        #expect(snap.looseBytes(of: a.id) < 100_000)
        #expect(a.fileCount == 2)
        #expect(snap.info(0)?.fileCount == 3)
        #expect(snap.info(0)?.folderCount == 3)
        #expect(a.modified != nil)
        #expect(snap.children(of: 0).map(\.name) == ["a", "b"])
    }

    @Test func hardLinksAndClonesCountOnce() async throws {
        let fx = try Fixture()
        let first = try fx.file("one.bin", size: 3_000_000)
        #expect(link(first, fx.path("two.bin")) == 0)
        #expect(clonefile(first, fx.path("three.bin"), 0) == 0)
        let snap = try await fx.scan()
        let total = try #require(snap.info(0)).bytes
        #expect(total >= 3_000_000 && total < 4_000_000)
        #expect(snap.children(of: 0).count == 3)
    }

    @Test func smallSharedFilesCountOnce() async throws {
        let fx = try Fixture()
        let first = try fx.file("one.bin", size: 500_000)
        #expect(link(first, fx.path("two.bin")) == 0)
        let total = try #require(try await fx.scan().info(0)).bytes
        #expect(total >= 500_000 && total < 900_000)
    }

    @Test func symlinksAreNotFollowedAndDeniedFoldersAreReported() async throws {
        let fx = try Fixture()
        try fx.file("real/data.bin", size: 2_000_000)
        try fx.folder("scanned/outer/locked")
        try fx.file("scanned/outer/locked/secret", size: 100)
        try fx.file("scanned/fine/x", size: 100)
        #expect(symlink(fx.path("real"), fx.path("scanned/link")) == 0)
        #expect(chmod(fx.path("scanned/outer/locked"), 0) == 0)
        let snap = try await fx.scan("scanned")
        #expect(snap.node("link") == nil)
        #expect(try #require(snap.info(0)).bytes < 1_000_000)
        #expect(snap.unreadableCount == 1)
        #expect(snap.node("outer/locked")?.isIncomplete == true)
        #expect(snap.node("outer")?.isIncomplete == true)
        #expect(snap.info(0)?.isIncomplete == true)
        #expect(snap.node("fine")?.isIncomplete == false)
    }

    @Test func oddNamesSurviveInPaths() async throws {
        let fx = try Fixture()
        let names = ["line\nbreak", "quo\"te'd", "emoji \u{1F600}", ".hidden"]
        for name in names { try fx.folder(name) }
        let snap = try await fx.scan()
        for name in names {
            let child = try #require(snap.children(of: 0).first { $0.name == name })
            #expect(snap.path(of: child.id) == fx.path(name))
            let identity = try #require(snap.identity(of: child.id))
            var st = stat()
            #expect(lstat(fx.path(name), &st) == 0)
            #expect(identity == FileIdentity(device: st.st_dev, inode: st.st_ino))
        }
        #expect(snap.path(of: 0) == fx.root)
        #expect(snap.ancestors(of: 1) == [0, 1])
    }

    @Test func badRootsThrow() async throws {
        let fx = try Fixture()
        try fx.file("plain")
        try fx.folder("locked")
        #expect(chmod(fx.path("locked"), 0) == 0)
        for (path, expected) in [("missing", "notAFolder"), ("plain", "notAFolder"), ("locked", "unreadableRoot")] {
            do {
                for try await _ in DiskScanner().scan(root: URL(fileURLWithPath: fx.path(path))) {}
                Issue.record("\(path) did not throw")
            } catch let error as ScanError {
                #expect("\(error)".hasPrefix(expected))
                #expect(error.errorDescription?.isEmpty == false)
            }
        }
    }

    @Test func rootThroughASymlinkIsResolved() async throws {
        let fx = try Fixture()
        try fx.folder("real/child")
        #expect(symlink(fx.path("real"), fx.path("alias")) == 0)
        #expect(try await fx.scan("alias").rootPath == fx.path("real"))
    }

    @Test func partialUpdatesArriveAndEndingEarlyStopsWorkers() async throws {
        let fx = try Fixture()
        for i in 0..<200 { try fx.folder("d\(i)/e") }
        let listed = Atomic<Int>(0)
        let stopped = Atomic<Bool>(false)
        var scanner = DiskScanner(workers: 2, protected: .none)
        scanner.hooks.interval = .milliseconds(20)
        scanner.hooks.willList = { _ in listed.add(1, ordering: .relaxed); usleep(5_000) }
        scanner.hooks.didStop = { stopped.store(true, ordering: .releasing) }
        do {
            for try await update in scanner.scan(root: URL(fileURLWithPath: fx.root)) {
                #expect(!update.isComplete)
                break
            }
        }
        for _ in 0..<500 where !stopped.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(10)) }
        let (didStop, count) = (stopped.load(ordering: .acquiring), listed.load(ordering: .relaxed))
        #expect(didStop)
        #expect(count < 401)
    }
}

@Test func partialUpdatesNameAFolderBeingRead() async throws {
    let fx = try Fixture()
    for index in 0..<20 { try fx.file("folder\(index)/a", size: 10) }
    var scanner = DiskScanner(workers: 1, protected: .none)
    scanner.hooks.interval = .milliseconds(1)
    scanner.hooks.willList = { _ in usleep(30_000) }
    var folders: [String] = []
    for try await update in scanner.scan(root: URL(fileURLWithPath: fx.root)) {
        if let folder = update.currentFolder { folders.append(folder) }
        if update.isComplete { #expect(update.currentFolder == nil) }
    }
    #expect(!folders.isEmpty && folders.allSatisfy { $0.hasPrefix(fx.root) })
}
