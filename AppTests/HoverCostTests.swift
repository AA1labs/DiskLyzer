import AppKit
import DiskEngine
import DiskInsight
import SwiftUI
import Testing
@testable import DiskLyzer

@Suite(.serialized) @MainActor struct HoverCostTests {
    /// Lets SwiftUI take the changes and draw.
    private func settle(_ window: NSWindow) async throws {
        try await Task.sleep(for: .milliseconds(30))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    @Test func aMovingPointerRedrawsNoMapAndOnlyTwoRows() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for index in 0..<12 { try fixture.write("more\(index)/a.bin", bytes: 400_000) }
        let store = UserDefaults(suiteName: "disklyzer-hover-\(UUID().uuidString)")!
        let model = AppModel(defaults: store)
        model.scan(fixture.root)
        await model.scanTask?.value
        await model.layoutTask?.value
        model.tab = .all
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1100, height: 760),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrowserView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        for _ in 0..<10 { try await settle(window) }
        let rows = model.map.children.map { "\($0.id)" }
        #expect(PerfCount.baseDraws > 0 && rows.count > 10)

        let changes = 40
        let (draws, updates) = (PerfCount.baseDraws, PerfCount.rowUpdates)
        for step in 0..<changes {
            // Leaving one row for the gap, then entering another, as scrolling does.
            model.hovered = step % 2 == 1 ? nil : rows[step % 8]
            try await settle(window)
            print("STEP \(step) \(PerfCount.rowUpdates - updates)")
        }
        let (drawn, updated) = (PerfCount.baseDraws - draws, PerfCount.rowUpdates - updates)
        print("HOVER \(changes) changes: \(drawn) base draws, \(updated) row updates")
        #expect(drawn == 0)
        #expect(updated <= changes * 2)
    }

    @Test func aBaseDrawOfAThousandBlocks() throws {
        var tree: [UInt32: [MapItem]] = [:]
        var sizes: [UInt32: UInt64] = [0: 1_000_000]
        var next: UInt32 = 1
        // Two hundred slices, each a chain five folders deep.
        for _ in 0..<200 {
            var parent: UInt32 = 0
            for _ in 0..<5 {
                tree[parent, default: []].append(MapItem(id: next, bytes: 5000, isFolder: true))
                sizes[next] = 5000
                parent = next
                next += 1
            }
        }
        var data = MapData()
        data.layout = MapLayout(source: Chains(sizes: sizes, kids: tree), root: 0)
        for (index, block) in data.layout.blocks.enumerated() {
            data.names[block.id] = "folder"
            if index % 3 < 2 { data.verdicts[block.id] = index % 3 == 0 ? .safe : .checkFirst }
        }
        #expect(data.layout.blocks.count >= 1000)
        let renderer = ImageRenderer(content: BaseRing(data: data, size: CGSize(width: 700, height: 700))
            .frame(width: 700, height: 700))
        renderer.scale = 2
        let before = PerfCount.baseDraws
        let time = ContinuousClock().measure { _ = renderer.cgImage }
        #expect(PerfCount.baseDraws > before)
        print("BASE DRAW \(data.layout.blocks.count) blocks: \(time)")
        #expect(time < .seconds(1))
    }
}

private struct Chains: MapSource {
    let sizes: [UInt32: UInt64]
    let kids: [UInt32: [MapItem]]

    func mapBytes(of id: UInt32) -> UInt64 { sizes[id] ?? 0 }
    func mapChildren(of id: UInt32) -> [MapItem] { kids[id] ?? [] }
}
