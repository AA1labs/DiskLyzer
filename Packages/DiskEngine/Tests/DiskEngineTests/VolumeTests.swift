import Foundation
import Testing
@testable import DiskEngine

@Suite struct VolumeTests {
    @Test func mountedVolumesIncludeTheStartupDisk() throws {
        let volumes = VolumeInfo.mounted()
        let startup = try #require(volumes.first { $0.url.path == "/" })
        #expect(!startup.name.isEmpty)
        #expect(startup.total > 0)
        #expect(startup.free <= startup.total)
        #expect(startup.freeWithPurgeable >= startup.free)
        #expect(startup.id == startup.url)
    }
}
