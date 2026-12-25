import DiskEngine
import Foundation
import Testing
@testable import DiskLyzer

@MainActor struct PickedRowTests {
    private func opened() async throws -> (model: AppModel, folder: URL, first: NodeID, second: NodeID) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
        for name in ["first", "second"] {
            let place = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data(count: 2_000_000).write(to: place.appendingPathComponent("data.bin"))
        }
        let model = AppModel(defaults: UserDefaults(suiteName: "picked-\(UUID().uuidString)")!)
        model.scan(folder)
        await model.scanTask?.value
        await model.layoutTask?.value
        let first = try #require(model.map.children.first { $0.name == "first" }).id
        let second = try #require(model.map.children.first { $0.name == "second" }).id
        return (model, folder, first, second)
    }

    @Test func theChatFollowsThePickedRow() async throws {
        let (model, folder, first, second) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.chat.isOpen = false
        model.picked = first
        #expect(model.target == first && model.selection == first && !model.chat.isOpen)
        #expect(model.prompt(for: "What is this?").contains("first"))
        model.looksInside = true
        model.picked = second
        #expect(model.target == second && !model.looksInside)
        model.picked = nil
        #expect(model.target == model.navigation.current)
    }

    @Test func theChatCanGoBackToTheOpenFolder() async throws {
        let (model, folder, first, _) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.picked = first
        model.askAboutOpenFolder()
        #expect(model.target == model.navigation.current && model.selection == nil)
    }

    @Test func clearingAnotherSelectionKeepsTheChat() async throws {
        let (model, folder, first, second) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.askAbout(first)
        model.selection = second
        model.picked = nil
        #expect(model.target == first)
    }

    @Test func aRowThatIsGoneLeavesTheChat() async throws {
        let (model, folder, first, _) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        model.picked = first
        model.picked = NodeID(999_999)
        #expect(model.target == first)
    }
}
