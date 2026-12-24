import Foundation
import Synchronization
import Testing
@testable import DiskEngine

@Suite struct RelatedFileTests {
    @Test func exactMatchesAreCertain() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let certain = [
            try mac.data("Application Support/com.foo.alpha"),
            try mac.data("Caches/com.foo.alpha"),
            try mac.entry("Preferences/com.foo.alpha.plist"),
            try mac.entry("Preferences/ByHost/com.foo.alpha.0A1B2C3D-1111-2222-3333-444455556666.plist"),
            try mac.data("Saved Application State/com.foo.alpha.savedState"),
            try mac.entry("Cookies/com.foo.alpha.binarycookies"),
            try mac.data("Containers/com.foo.alpha"),
        ]
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(Set(scan.items.map(\.path)) == Set(certain))
        #expect(scan.items.allSatisfy { $0.confidence == .certain && $0.isPreselected })
        #expect(scan.items.allSatisfy { $0.bytes > 0 && !$0.needsAdministrator && !$0.reason.isEmpty })
    }

    @Test func prefixTrapAndUnconfirmedPrefixes() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.app")
        try mac.data("Caches/com.foo.application")
        let helper = try mac.data("Caches/com.foo.app.helper")
        let scan = try await mac.related(["com.foo.app"])
        #expect(scan.items.map(\.path) == [helper])
        #expect(scan.items.first?.confidence == .possible)
    }

    @Test func anotherAppsExactItemIsNotOfferedByPrefix() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.app")
        try mac.app("Canary", "com.foo.app.canary")
        let own = try mac.data("Caches/com.foo.app.canary")
        #expect(try await mac.related(["com.foo.app"]).items.isEmpty)
        #expect(try await mac.related(["com.foo.app.canary"]).item(own)?.confidence == .certain)
    }

    @Test func embeddedContainersAreCertainOnlyUnderTheAppsOwnIdentifier() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", embedded: ["PlugIns/Share.appex": "com.foo.alpha.share",
                                                        "XPCServices/P.xpc": "org.other.pasteboard"])
        let own = try mac.data("Containers/com.foo.alpha.share")
        let borrowed = try mac.data("Containers/org.other.pasteboard")
        let scripts = try mac.data("Application Scripts/org.other.pasteboard")
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(scan.item(own)?.confidence == .certain)
        #expect(scan.item(borrowed)?.confidence == .possible)
        #expect(scan.item(scripts)?.confidence == .possible)
        #expect(scan.item(borrowed)?.reason.contains("other software") == true)
    }

    @Test func appleGroupContainersAreOnlyPossible() async throws {
        let mac = try AppFixture()
        try mac.app("Porter", "com.apple.porter", groups: ["group.com.apple.delivery"])
        let group = try mac.data("Group Containers/group.com.apple.delivery")
        let scripts = try mac.data("Application Scripts/group.com.apple.delivery")
        let scan = try await mac.related(["com.apple.porter"])
        #expect(scan.item(group)?.confidence == .possible)
        #expect(scan.item(scripts)?.confidence == .possible)
    }

    @Test func oneIndexServesEverySelectionWithoutRepeatingWork() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        try mac.app("Beta", "com.foo.beta")
        let alpha = try mac.data("Caches/com.foo.alpha")
        let beta = try mac.data("Caches/com.foo.beta")
        let installed = try await mac.installed()
        let measured = Mutex<[String]>([])
        let index = try await RelatedFileFinder(roots: mac.roots, protected: .none) { path in
            measured.withLock { $0.append(path) }
            return true
        }.index(installed: installed)
        try mac.data("Logs/com.foo.alpha")
        let one = try await index.items(for: Array(installed.prefix(1)))
        let both = try await index.items(for: installed)
        #expect(one.items.map(\.path) == [alpha])
        #expect(both.items.map(\.path) == [alpha, beta])
        #expect(both.items.allSatisfy { $0.bytes > 0 })
        #expect(measured.withLock { $0 } == [alpha, beta])
    }

    @Test func nameAndVendorMatchesArePossibleAndGenericNamesNeverMatch() async throws {
        let mac = try AppFixture()
        try mac.app("Sketchy", "com.vendor.sketchy")
        try mac.app("Data", "org.thing.data")
        try mac.app("Notes", "org.thing.notes")
        let byName = try mac.data("Application Support/Sketchy")
        let vendor = try mac.data("Application Support/vendor")
        try mac.data("Application Support/Data")
        try mac.data("Application Support/Notes")
        let scan = try await mac.related(["com.vendor.sketchy", "org.thing.data", "org.thing.notes"])
        #expect(Set(scan.items.map(\.path)) == [byName, vendor])
        #expect(scan.items.allSatisfy { $0.confidence == .possible && !$0.isPreselected })
    }

    @Test func sharedGroupIsPossibleUntilBothAppsAreSelected() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", groups: ["TEAM.shared"])
        try mac.app("Beta", "com.foo.beta", groups: ["TEAM.shared"])
        let group = try mac.data("Group Containers/TEAM.shared")
        let one = try await mac.related(["com.foo.alpha"])
        #expect(one.item(group)?.confidence == .possible)
        #expect(one.item(group)?.reason.contains("Beta") == true)
        let both = try await mac.related(["com.foo.alpha", "com.foo.beta"])
        #expect(both.items.map(\.path) == [group])
        #expect(both.item(group)?.confidence == .certain)
        #expect(both.item(group)?.owners.count == 2)
    }

    @Test func groupsAreCertainOnlyWhenDeclared() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", groups: ["group.com.foo"])
        let declared = try mac.data("Group Containers/group.com.foo")
        let guessed = try mac.data("Group Containers/TEAM.com.foo.alpha")
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(scan.item(declared)?.confidence == .certain)
        #expect(scan.item(guessed)?.confidence == .possible)
    }

    @Test func appleItemsAreNeverOfferedForOtherApps() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha", embedded: ["XPCServices/x.xpc": "com.apple.thing"],
                    groups: ["group.com.apple.notes"])
        try mac.data("Group Containers/group.com.apple.notes")
        try mac.data("Containers/com.apple.thing")
        #expect(try await mac.related(["com.foo.alpha"]).items.isEmpty)
    }

    @Test func linksAreNeverOfferedOrFollowed() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        try mac.fx.file("precious/keep", size: 4_000_000)
        try mac.fx.folder("Home/Library/Caches")
        #expect(symlink(mac.fx.path("precious"), mac.fx.path("Home/Library/Caches/com.foo.alpha")) == 0)
        let support = try mac.data("Application Support/com.foo.alpha")
        #expect(symlink(mac.fx.path("precious"), support + "/out") == 0)
        #expect(symlink(mac.fx.path("precious"), mac.fx.path("Home/Library/Logs")) == 0)
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(scan.items.map(\.path) == [support])
        #expect((scan.items.first?.bytes ?? .max) < 1_000_000)
        #expect(scan.unreadable == [mac.fx.path("Home/Library/Logs")])
    }

    @Test func launchItemsAndSystemLibrary() async throws {
        let mac = try AppFixture()
        let app = try mac.app("Alpha", "com.foo.alpha")
        try mac.plist("Home/Library/LaunchAgents/whatever.plist",
                      ["ProgramArguments": [app + "/Contents/MacOS/Alpha", "-d"]])
        try mac.plist("Home/Library/LaunchAgents/unrelated.plist", ["Program": "/usr/bin/true"])
        try mac.plist("Library/LaunchDaemons/com.foo.alpha.plist", ["Program": "/usr/bin/true"])
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(scan.items.count == 2)
        let agent = scan.item(mac.fx.path("Home/Library/LaunchAgents/whatever.plist"))
        #expect(agent?.confidence == .certain && agent?.kind == .launchAgent)
        let daemon = scan.item(mac.fx.path("Library/LaunchDaemons/com.foo.alpha.plist"))
        #expect(daemon?.needsAdministrator == true && daemon?.isPreselected == false)
    }

    @Test func reportsUnreadableLocationsAndItems() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        try mac.data("Logs/com.foo.alpha")
        chmod(cache, 0)
        chmod(mac.fx.path("Home/Library/Logs"), 0)
        let scan = try await mac.related(["com.foo.alpha"])
        #expect(scan.unreadable.sorted() == [cache, mac.fx.path("Home/Library/Logs")])
    }

    @Test func protectedPathsAreNotOffered() async throws {
        let mac = try AppFixture()
        try mac.app("Alpha", "com.foo.alpha")
        let cache = try mac.data("Caches/com.foo.alpha")
        let scan = try await mac.related(["com.foo.alpha"],
                                         protected: ProtectedPaths(subtrees: [cache], exact: []))
        #expect(scan.items.isEmpty)
    }

    @Test func systemRulesAllowLibraryChildrenAndApps() {
        let rules = ProtectedPaths.standard(volumes: [])
        let home = NSHomeDirectory()
        #expect(!rules.covers("/Applications/Some.app"))
        #expect(!rules.covers(home + "/Library/Containers/com.foo.alpha"))
        #expect(!rules.covers(home + "/Library/Preferences/com.foo.alpha.plist"))
        #expect(rules.covers(home + "/Library/Preferences"))
        #expect(rules.covers("/Library/Caches/com.foo.alpha"))
    }
}
