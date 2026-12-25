import Foundation
import Testing
@testable import DiskEngine

/// Run with DISKLYZER_MEASURE=1 in a release build.
@Suite struct RememberedMeasureTests {
    private static var wanted: Bool { ProcessInfo.processInfo.environment["DISKLYZER_MEASURE"] == "1" }

    @Test(.enabled(if: wanted)) func millionNodes() throws {
        var builder = TreeBuilder(rootPath: "/made-up", protected: .none)
        var folders: [NodeID] = [0]
        var count = 1
        var next = 0
        while count < 1_000_000 {
            var listing = Listing()
            for index in 0..<20 {
                listing.addKid(name: Array("some-file-name-\(index)".utf8), isFolder: index < 4)
                if index >= 4 { listing.kids[index].bytes = 1_000_000 }
            }
            listing.allocated = 16_000_000
            let ids = builder.add(listing, to: folders[next])
            next += 1
            folders.append(contentsOf: ids.prefix(4))
            count += ids.count
        }
        let scan = RememberedScan(snapshot: builder.finished(), finished: .now, volume: nil)
        let clock = ContinuousClock()
        var data = Data()
        let saved = clock.measure { data = scan.data() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("measure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        var loaded: RememberedScan?
        let read = try clock.measure { loaded = try RememberedScan(data: Data(contentsOf: file)) }
        #expect(loaded?.snapshot.nodes.count == count)
        print("MEASURE nodes \(count) bytes \(data.count) encode \(saved) load \(read)")
    }
}
