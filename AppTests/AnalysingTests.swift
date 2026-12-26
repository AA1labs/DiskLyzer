import Foundation
import Testing
import DiskEngine
@testable import DiskLyzer

@Suite struct AnalysingTests {
    @Test("The share done stays between nothing and all", arguments: [
        (0, 24, 0.0), (6, 24, 0.25), (24, 24, 1.0), (30, 24, 1.0), (-1, 24, 0.0),
    ])
    func fraction(done: Int, total: Int, share: Double) {
        #expect(Analysing.fraction(done, of: total) == share)
    }

    @Test func noShareWithoutATotal() {
        #expect(Analysing.fraction(3, of: 0) == nil)
        #expect(Analysing.fraction(3, of: -1) == nil)
    }

    @Test func countOfAKnownTotal() {
        #expect(Analysing.position(7, of: 24) == "7 of 24")
        #expect(Analysing.position(25, of: 24) == "24 of 24")
        #expect(Analysing.position(4, of: 9, "item") == "4 of 9 items")
        #expect(Analysing.position(1, of: 1, "item") == "1 of 1 item")
    }

    @Test func noCountWithoutATotal() {
        #expect(Analysing.position(7, of: 0) == nil)
    }

    @Test func figureOnlyWhenSomethingIsKnown() {
        #expect(Analysing(.quickClean, title: "Checking caches").figure == nil)
        #expect(Analysing(.quickClean, title: "Checking caches", bytes: 8_400_000_000).figure
            == Format.bytes(8_400_000_000))
        #expect(Analysing(.applications, title: "Reading applications", tally: "84 apps").figure == "84 apps")
    }

    @Test func spokenStatesTitleCountAndSize() {
        let now = Analysing(.quickClean, title: "Checking caches", bytes: 2_000, count: "7 of 24")
        #expect(now.spokenValue == "7 of 24, \(Format.bytes(2_000)) found")
        #expect(now.spoken == "Checking caches, 7 of 24, \(Format.bytes(2_000)) found")
        #expect(Analysing(.leftovers, title: "Looking for leftovers").spoken == "Looking for leftovers")
    }
}

@Suite @MainActor struct FinScreenTests {
    @Test func eachScreenShowsItsOwnKind() {
        #expect(QuickCleanModel().checking.kind == .quickClean)
        #expect(QuickCleanModel.Removing(number: 1, total: 2, name: "npm cache").analysing.kind == .trash)
        #expect(SweepModel(kind: .leftovers).checking.kind == .leftovers)
        #expect(SweepModel(kind: .installers).checking.kind == .installers)
        #expect(DuplicatesModel().checking.kind == .duplicates)
        #expect(UninstallModel().reading.kind == .applications)
        #expect(LargeFilesModel().checking.kind == .largeFiles)
        #expect(TrashProgress(done: 1, total: 2, freedBytes: 3).analysing.kind == .trash)
        let scan = AppModel.ScanProgress(url: URL(fileURLWithPath: "/")).analysing(name: "Disk")
        #expect(scan.kind == .scan && scan.title == "Scanning Disk")
    }

    @Test func aMoveToTheTrashSaysWhatMovesAndHowFarOnlyIfKnown() {
        let one = TrashMove(items: 1, bytes: 2_000).analysing
        #expect(one.kind == .trash && one.fraction == nil)
        #expect(one.spoken == "Moving to Trash, 1 item, \(Format.bytes(2_000)) to move")
        #expect(TrashMove(items: 14, bytes: 2_000, done: 2, steps: 8).analysing.fraction == 0.25)
        let back = TrashMove(items: 3, bytes: 2_000, isUndo: true).analysing
        #expect(back.spoken == "Putting back, 3 items, \(Format.bytes(2_000)) to put back")
    }

    @Test func removingSaysTheCountButNotWhatIsRemoved() {
        let now = QuickCleanModel.Removing(number: 7, total: 24, name: "npm cache").analysing
        #expect(now.spokenValue == "7 of 24")
        #expect(![now.title, now.figure ?? "", now.spoken].contains { $0.contains("npm") })
    }

    @Test func aScanSaysWhatWasFoundAndHowFarItIs() {
        let gauge = ScanGauge.empty.taking(found: 450, used: 1000)
        let disk = AppModel.ScanProgress(url: URL(fileURLWithPath: "/"), bytes: 450, items: 3, used: 1000,
                                         gauge: gauge).analysing(name: "Disk")
        #expect(disk.fraction == 0.45 && disk.figure == Format.bytes(450))
        #expect(disk.spokenValue == "3 items, about 45% of used space, \(Format.bytes(450)) found")
        let folder = AppModel.ScanProgress(url: URL(fileURLWithPath: "/a"), bytes: 450, items: 1)
            .analysing(name: "a")
        #expect(folder.fraction == nil && folder.spokenValue == "1 item, \(Format.bytes(450)) found")
    }
}
