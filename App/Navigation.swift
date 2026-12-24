import DiskEngine

/// Where the user is in the tree. Every change returns a new value.
struct Navigation: Equatable {
    private(set) var current: NodeID = 0
    private(set) var backStack: [NodeID] = []
    private(set) var forwardStack: [NodeID] = []

    func entering(_ id: NodeID) -> Navigation {
        guard id != current else { return self }
        return Navigation(current: id, backStack: backStack + [current], forwardStack: [])
    }

    func goingUp(parent: NodeID?) -> Navigation {
        parent.map(entering) ?? self
    }

    func goingBack() -> Navigation {
        guard let previous = backStack.last else { return self }
        return Navigation(current: previous, backStack: backStack.dropLast(), forwardStack: forwardStack + [current])
    }

    func goingForward() -> Navigation {
        guard let next = forwardStack.last else { return self }
        return Navigation(current: next, backStack: backStack + [current], forwardStack: forwardStack.dropLast())
    }

    /// After a removal. `trail` leads from the root to the current node as it was before.
    func recovering(trail: [NodeID], isAlive: (NodeID) -> Bool) -> Navigation {
        let place = isAlive(current) ? current : trail.last(where: isAlive) ?? 0
        return Navigation(current: place,
                          backStack: backStack.filter { isAlive($0) && $0 != place },
                          forwardStack: forwardStack.filter { isAlive($0) && $0 != place })
    }
}

extension Navigation {
    fileprivate init(current: NodeID, backStack: ArraySlice<NodeID>, forwardStack: [NodeID]) {
        self.init(current: current, backStack: Array(backStack), forwardStack: forwardStack)
    }

    fileprivate init(current: NodeID, backStack: [NodeID], forwardStack: ArraySlice<NodeID>) {
        self.init(current: current, backStack: backStack, forwardStack: Array(forwardStack))
    }
}
