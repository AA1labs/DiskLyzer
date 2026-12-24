import Testing
@testable import DiskInsight

struct TreeSource: MapSource {
    var sizes: [UInt32: UInt64]
    var kids: [UInt32: [MapItem]]
    func mapBytes(of id: UInt32) -> UInt64 { sizes[id] ?? 0 }
    func mapChildren(of id: UInt32) -> [MapItem] { kids[id] ?? [] }

    /// Builds a source from parent -> [(id, bytes, isFolder)].
    init(rootBytes: UInt64, _ tree: [UInt32: [(UInt32, UInt64, Bool)]]) {
        sizes = [0: rootBytes]
        kids = [:]
        for (parent, list) in tree {
            kids[parent] = list.map { MapItem(id: $0.0, bytes: $0.1, isFolder: $0.2) }
            for item in list { sizes[item.0] = item.1 }
        }
    }
}

let sample = TreeSource(rootBytes: 1000, [
    0: [(1, 600, true), (2, 300, true), (3, 100, false)],
    1: [(4, 400, true), (5, 200, false)],
    4: [(6, 400, true)],
    6: [(7, 400, true)],
    7: [(8, 400, true)],
    8: [(9, 400, true)],
    9: [(10, 400, true)],
    10: [(11, 400, false)],
])

@Suite struct MapLayoutTests {
    @Test func spansAreProportionalNestedAndNeverOverlap() throws {
        let blocks = MapLayout(source: sample, root: 0).blocks
        let one = try #require(blocks.first { $0.node == 1 })
        let two = try #require(blocks.first { $0.node == 2 })
        #expect(one.start == 0 && abs(one.end - 0.6) < 1e-9)
        #expect(abs(two.start - 0.6) < 1e-9 && abs(two.end - 0.9) < 1e-9)
        #expect(one.depth == 1 && one.parent == 0 && one.kind == .folder)
        #expect(blocks.first { $0.node == 3 }?.kind == .file)
        for block in blocks where block.depth > 1 {
            let parent = try #require(blocks.first { $0.node == block.parent })
            #expect(block.start >= parent.start - 1e-9 && block.end <= parent.end + 1e-9)
            #expect(block.depth == parent.depth + 1)
        }
        for depth in Set(blocks.map(\.depth)) {
            let ring = blocks.filter { $0.depth == depth }.sorted { $0.start < $1.start }
            for (a, b) in zip(ring, ring.dropFirst()) { #expect(a.end <= b.start + 1e-9) }
        }
        #expect(Set(blocks.map(\.id)).count == blocks.count)
        #expect(blocks.allSatisfy { $0.hue >= 0 && $0.hue < 1 })
    }

    @Test func smallChildrenAndLooseBytesMergeAtEndOfParent() throws {
        let source = TreeSource(rootBytes: 10_000, [0: [(1, 9000, true), (2, 10, false), (3, 5, false)]])
        let blocks = MapLayout(source: source, root: 0).blocks.filter { $0.depth == 1 }
        #expect(blocks.count == 2)
        let smaller = try #require(blocks.last)
        #expect(smaller.kind == .smaller && smaller.node == nil && smaller.parent == 0)
        #expect(abs(smaller.start - 0.9) < 1e-9 && abs(smaller.end - 1) < 1e-9)
    }

    @Test func fillLeavesAGapAndIsClamped() {
        #expect(abs((MapLayout(source: sample, root: 0, fill: 0.75).blocks.map(\.end).max() ?? 0) - 0.75) < 1e-9)
        #expect((MapLayout(source: sample, root: 0, fill: 3).blocks.map(\.end).max() ?? 0) <= 1)
        #expect(MapLayout(source: sample, root: 0, fill: -1).blocks.isEmpty)
        #expect(MapLayout(source: sample, root: 0, fill: .nan).blocks.isEmpty)
    }

    @Test func maxDepthLimitsRings() {
        #expect(MapLayout(source: sample, root: 0, maxDepth: 2).blocks.map(\.depth).max() == 2)
        #expect(MapLayout(source: sample, root: 0, maxDepth: 0).blocks.isEmpty)
    }

    @Test func emptyZeroByteAndSingleChildRoots() {
        #expect(MapLayout(source: TreeSource(rootBytes: 0, [:]), root: 0).blocks.isEmpty)
        #expect(MapLayout(source: TreeSource(rootBytes: 0, [0: [(1, 0, true)]]), root: 0).blocks.isEmpty)
        let looseOnly = MapLayout(source: TreeSource(rootBytes: 50, [:]), root: 0).blocks
        #expect(looseOnly.map(\.kind) == [.smaller])
        let single = MapLayout(source: TreeSource(rootBytes: 50, [0: [(1, 50, true)]]), root: 0).blocks
        // The child folder's own bytes are all loose, so they fill the ring above it.
        #expect(single.map(\.kind) == [.folder, .smaller])
        #expect(single.allSatisfy { $0.start == 0 && $0.end == 1 })
    }

    @Test func childrenLargerThanParentStayInside() {
        let source = TreeSource(rootBytes: 10, [0: [(1, 30, true), (2, 10, true)]])
        let blocks = MapLayout(source: source, root: 0).blocks
        #expect(blocks.allSatisfy { $0.end <= 1 + 1e-9 })
        #expect(blocks.filter { $0.depth == 1 }.count == 2)
    }

    @Test func largeSourceLaysOutQuickly() {
        var tree: [UInt32: [(UInt32, UInt64, Bool)]] = [:]
        var sizes: [UInt32: UInt64] = [:]
        let count: UInt32 = 100_000
        // Ten children per node, sized bottom up.
        for id in stride(from: count, through: 1, by: -1) {
            let size = max(sizes[id] ?? 0, 4096)
            let parent = (id - 1) / 10
            sizes[parent, default: 0] += size
            tree[parent, default: []].append((id, size, true))
        }
        let source = TreeSource(rootBytes: sizes[0]!, tree.mapValues { $0.sorted { $0.1 > $1.1 } })
        let clock = ContinuousClock()
        var blocks = 0
        let elapsed = clock.measure { blocks = MapLayout(source: source, root: 0).blocks.count }
        print("LAYOUT 100k items: \(elapsed), \(blocks) blocks")
        #expect(blocks > 0)
        #if DEBUG
        #expect(elapsed < .seconds(1))
        #else
        #expect(elapsed < .milliseconds(50))
        #endif
    }
}
