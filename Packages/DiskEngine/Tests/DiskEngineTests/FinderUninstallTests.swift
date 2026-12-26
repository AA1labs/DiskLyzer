import Foundation
import Synchronization
import Testing
@testable import DiskEngine

/// Apps that need an administrator, with a stand-in for Finder. No real event is ever sent.
@Suite struct FinderUninstallTests {
    /// Two apps that need an administrator, in a folder this user cannot write, and their caches.
    private func locked(_ names: [String] = ["One", "Two"]) async throws
        -> (mac: AppFixture, apps: [InstalledApp], items: [RelatedItem], caches: [String]) {
        let mac = try AppFixture()
        var caches: [String] = []
        for name in names {
            try mac.app(name, "com.foo.\(name.lowercased())", in: "Applications/Managed")
            caches.append(try mac.data("Caches/com.foo.\(name.lowercased())"))
        }
        let apps = try await mac.installed()
        let items = try await mac.related(names.map { "com.foo.\($0.lowercased())" }).items
        chmod(mac.fx.path("Applications/Managed"), 0o555)
        return (mac, apps, items, caches)
    }

    @Test func severalAdministratorAppsGoInOneCallAfterTheOthers() async throws {
        let mac = try AppFixture()
        let mine = try mac.app("Zed", "com.foo.zed")
        try mac.app("One", "com.foo.one", in: "Applications/Managed")
        try mac.app("Two", "com.foo.two", in: "Applications/Managed")
        let apps = try await mac.installed()
        chmod(mac.fx.path("Applications/Managed"), 0o555)
        let steps = Mutex<[String]>([])
        let report = await mac.uninstaller(mover: mac.finder()).remove(apps: apps, items: []) { done, name in
            steps.withLock { $0.append("\(done) \(name ?? "-")") }
        }
        #expect(mac.finderBatches.withLock { $0 } == 1 && mac.finderCalls.paths.count == 2)
        #expect(mac.trashLog.paths == [mine])
        #expect(report.results.map(\.item.path) == apps.map(\.path))
        #expect(report.results.allSatisfy { $0.error == nil && $0.trashed != nil })
        #expect(steps.withLock { $0 } == ["0 Zed", "1 2 apps with Finder", "3 -"])
    }

    @Test func anAppThatFailsItsCheckIsLeftOutOfTheCall() async throws {
        let (mac, apps, _, _) = try await locked()
        chmod(mac.fx.path("Applications/Managed"), 0o755)
        try mac.fx.folder("Applications/Managed/One.app/Contents/repo/.git")
        chmod(mac.fx.path("Applications/Managed"), 0o555)
        let report = await mac.uninstaller(mover: mac.finder()).remove(apps: apps, items: [])
        #expect(mac.finderCalls.paths == [apps[1].path])
        #expect(report.results.first?.error != nil && mac.exists(apps[0].path))
        #expect(report.results.last?.error == nil && !mac.exists(apps[1].path))
    }

    @Test func aCancelledPasswordKeepsAppsAndTheirFiles() async throws {
        let (mac, apps, items, caches) = try await locked()
        let report = await mac.uninstaller(mover: .cancelling).remove(apps: apps, items: items)
        #expect(report.results.map(\.error) == Array(repeating: "You cancelled the password.", count: 2))
        #expect((apps.map(\.path) + caches).allSatisfy { mac.exists($0) })
        #expect(Set(report.skipped.map(\.path)) == Set(caches))
    }

    @Test func whatMovedIsReadFromTheDiskNotFromTheReply() async throws {
        let (mac, apps, items, caches) = try await locked()
        let mover = mac.finder(leaving: ["Two.app"], failing: .timedOut)
        let report = await mac.uninstaller(mover: mover).remove(apps: apps, items: items)
        #expect(report.results.first { $0.item.path == apps[0].path }?.error == nil)
        #expect(report.results.first { $0.item.path == apps[1].path }?.error == "Finder did not answer.")
        #expect(!mac.exists(caches[0]) && mac.exists(caches[1]))
    }

    @Test func aReplyWithoutAnErrorDoesNotCountAsAMove() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let report = await mac.uninstaller(mover: mac.finder(leaving: ["One.app"])).remove(apps: apps, items: [])
        #expect(report.results.first?.error == "It was not moved.")
    }

    @Test func theTrashPlaceIsFoundByIdentityAndRestoredUnderItsName() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let report = await mac.uninstaller(mover: mac.finder(naming: { "renamed 12.00 \($0)" }))
            .remove(apps: apps, items: [])
        #expect(report.results.first?.trashed?.path == mac.fx.path("Trash/renamed 12.00 One.app"))
        let parent = mac.fx.path("Applications/Managed")
        // Finder gets the folder open and, unlike a real one here, leaves it so for the rename.
        let opening = PrivilegedMover(trash: { _ in }, move: { url, folder in
            try #require(folder.path == parent && url.path.hasPrefix(mac.fx.root + "/"))
            chmod(parent, 0o755)
            try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
        })
        #expect(await mac.uninstaller(mover: opening).restore(report).isEmpty)
        #expect(mac.exists(apps[0].path) && !mac.exists(parent + "/renamed 12.00 One.app"))
    }

    @Test func aRenamedFolderThatCouldNotGetItsNameBackStaysInTheTrash() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let uninstaller = mac.uninstaller(mover: mac.finder(naming: { "renamed 12.00 \($0)" }))
        let report = await uninstaller.remove(apps: apps, items: [])
        let trashed = mac.fx.path("Trash/renamed 12.00 One.app")
        chmod(trashed, 0o555)
        defer { chmod(trashed, 0o755) }
        let calls = mac.finderCalls.paths.count
        #expect(await uninstaller.restore(report).first?.reason.contains("Put Back") == true)
        #expect(mac.finderCalls.paths.count == calls && mac.exists(trashed))
    }

    @Test func anUnwritableAppGoesBackThroughFinder() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let uninstaller = mac.uninstaller(mover: mac.finder())
        let report = await uninstaller.remove(apps: apps, items: [])
        // As on a real Mac: an administrator may write in the folder, but not in the app.
        chmod(mac.fx.path("Applications/Managed"), 0o755)
        chmod(mac.fx.path("Trash/One.app"), 0o555)
        let calls = mac.finderCalls.paths.count
        #expect(await uninstaller.restore(report).isEmpty)
        chmod(apps[0].path, 0o755)
        #expect(mac.finderCalls.paths.count == calls + 1 && mac.exists(apps[0].path))
    }

    @Test func restoringNeverReplacesWhatHasTheName() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let uninstaller = mac.uninstaller(mover: mac.finder())
        let report = await uninstaller.remove(apps: apps, items: [])
        chmod(mac.fx.path("Applications/Managed"), 0o755)
        try mac.fx.folder("Applications/Managed/One.app")
        chmod(mac.fx.path("Applications/Managed"), 0o555)
        let calls = mac.finderCalls.paths.count
        #expect(await uninstaller.restore(report).first?.reason == RestoreError.nameTaken.errorDescription)
        #expect(mac.finderCalls.paths.count == calls && mac.exists(mac.fx.path("Trash/One.app")))
    }

    @Test func aRestoreFinderRefusesSaysWhy() async throws {
        let (mac, apps, _, _) = try await locked(["One"])
        let report = await mac.uninstaller(mover: mac.finder()).remove(apps: apps, items: [])
        let failed = await mac.uninstaller(mover: .cancelling).restore(report)
        #expect(failed.map(\.reason) == ["You cancelled the password."])
        #expect(!mac.exists(apps[0].path))
    }

    @Test("Each Finder error in plain words", arguments: [
        (-128, "You cancelled the password."),
        (-1743, "DiskLyzer may not control Finder. Allow it in System Settings > Privacy & Security > Automation."),
        (-1712, "Finder did not answer."), (-600, "Finder is not running."),
        (-5000, "Finder could not do it (error -5000)."),
    ])
    func errorText(code: Int, text: String) {
        #expect(FinderError(code: code).errorDescription == text)
    }

    @Test func theMoveToTrashEventListsFileURLs() throws {
        let urls = [URL(fileURLWithPath: "/tmp/a \"quoted\" 'name'.app"), URL(fileURLWithPath: "/tmp/🚀 b.app")]
        let event = FinderEvent.delete(urls)
        #expect(event.eventClass == fourCC("core") && event.eventID == fourCC("delo"))
        let list = try #require(event.paramDescriptor(forKeyword: fourCC("----")))
        #expect(list.numberOfItems == 2)
        for (index, url) in urls.enumerated() {
            let item = try #require(list.atIndex(index + 1))
            #expect(item.descriptorType == fourCC("furl") && item.fileURLValue?.path == url.path)
        }
    }

    @Test func theMoveAndEmptyEvents() {
        let item = URL(fileURLWithPath: "/tmp/x.app"), folder = URL(fileURLWithPath: "/tmp/y", isDirectory: true)
        let move = FinderEvent.move(item, into: folder)
        #expect(move.eventClass == fourCC("core") && move.eventID == fourCC("move"))
        #expect(move.paramDescriptor(forKeyword: fourCC("----"))?.fileURLValue?.path == item.path)
        #expect(move.paramDescriptor(forKeyword: fourCC("insh"))?.fileURLValue?.path == folder.path)
        let empty = FinderEvent.empty()
        #expect(empty.eventClass == fourCC("fndr") && empty.eventID == fourCC("empt"))
    }

    @Test func aReplyWithAnErrorNumberIsAFailure() throws {
        let reply = FinderEvent.empty()
        try FinderEvent.check(reply)
        reply.setParam(NSAppleEventDescriptor(int32: -128), forKeyword: fourCC("errn"))
        #expect(throws: FinderError.cancelled) { try FinderEvent.check(reply) }
    }
}
