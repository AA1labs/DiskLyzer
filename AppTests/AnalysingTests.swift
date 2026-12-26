import Foundation
import Testing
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

    @Test func figureOnlyWhenASizeIsKnown() {
        #expect(Analysing(title: "Checking caches").figure == nil)
        #expect(Analysing(title: "Checking caches", bytes: 8_400_000_000).figure == Format.bytes(8_400_000_000))
    }

    @Test func spokenStatesTitleAndProgressButNotThePlace() {
        let now = Analysing(title: "Checking caches", bytes: 2_000, place: "~/Library/secret", count: "7 of 24")
        #expect(now.spoken == "Checking caches, 7 of 24, \(Format.bytes(2_000)) found")
        #expect(Analysing(title: "Looking for leftovers").spoken == "Looking for leftovers")
    }
}
