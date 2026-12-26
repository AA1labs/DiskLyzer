/// Measures several at a time and hands over each size as it comes, nil where it cannot be read.
@MainActor func measureEach(_ paths: [String], atOnce: Int, size: @escaping @Sendable (String) async -> UInt64?,
                            found: (String, UInt64?) -> Void) async {
    await withTaskGroup(of: (String, UInt64?).self) { group in
        var waiting = paths.makeIterator()
        func startNext() {
            guard let path = waiting.next() else { return }
            group.addTask { (path, await size(path)) }
        }
        for _ in 0..<atOnce { startNext() }
        for await (path, bytes) in group {
            if Task.isCancelled { return group.cancelAll() }
            found(path, bytes)
            startNext()
        }
    }
}
