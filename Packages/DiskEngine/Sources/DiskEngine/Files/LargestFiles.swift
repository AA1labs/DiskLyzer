extension DiskSnapshot {
    /// The largest files at or below `scope`, largest first and then by ID. Only files that have a
    /// node of their own, about 1 MB or more, are known.
    public func largestFiles(in scope: NodeID, limit: Int) -> [NodeInfo] {
        guard limit > 0 else { return [] }
        var top = TopSelection<NodeID>(limit: limit) { a, b in
            (nodes[Int(a)].bytes, b) > (nodes[Int(b)].bytes, a)
        }
        forEachFile(in: scope) { top.offer($0) }
        return top.sorted().compactMap(info)
    }

    /// One pass over the nodes, which relies on parents having lower IDs than their children.
    func forEachFile(in scope: NodeID, _ body: (NodeID) -> Void) {
        let first = Int(scope)
        guard first < nodes.count, !nodes[first].flags.contains(.removed) else { return }
        var inside = [Bool](repeating: false, count: nodes.count)
        inside[first] = true
        for i in first..<nodes.count {
            if i > first { inside[i] = inside[Int(nodes[i].parent)] }
            if inside[i] && nodes[i].flags.isDisjoint(with: [.folder, .removed]) { body(NodeID(i)) }
        }
    }
}

/// Keeps the best `limit` elements offered, in a heap whose top is the worst of them.
struct TopSelection<Element> {
    private var heap: [Element] = []
    private let limit: Int
    private let isBetter: (Element, Element) -> Bool

    init(limit: Int, isBetter: @escaping (Element, Element) -> Bool) {
        self.limit = limit
        self.isBetter = isBetter
    }

    mutating func offer(_ element: Element) {
        if heap.count < limit {
            heap.append(element)
            siftUp(heap.count - 1)
        } else if let worst = heap.first, isBetter(element, worst) {
            heap[0] = element
            siftDown(0)
        }
    }

    func sorted() -> [Element] { heap.sorted(by: isBetter) }

    private mutating func siftUp(_ start: Int) {
        var at = start
        while at > 0 && isBetter(heap[(at - 1) / 2], heap[at]) {
            heap.swapAt(at, (at - 1) / 2)
            at = (at - 1) / 2
        }
    }

    private mutating func siftDown(_ start: Int) {
        var at = start
        while true {
            var worst = at
            for child in [2 * at + 1, 2 * at + 2] where child < heap.count && isBetter(heap[worst], heap[child]) {
                worst = child
            }
            if worst == at { return }
            heap.swapAt(at, worst)
            at = worst
        }
    }
}
