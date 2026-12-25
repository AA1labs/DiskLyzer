import AppKit
import Testing
@testable import DiskLyzer

@Suite struct ToolIconTests {
    @Test("Every tool has its own drawing that follows the text colour", arguments: Tool.allCases)
    func icon(tool: Tool) throws {
        let image = try #require(NSImage(named: tool.icon))
        #expect(image.isTemplate)
        #expect(Tool.allCases.filter { $0.icon == tool.icon }.count == 1)
    }
}
