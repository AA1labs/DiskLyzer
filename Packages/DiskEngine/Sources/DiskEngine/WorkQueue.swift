/// The folders still to be listed, taken depth first so that folders finish one after another.
/// Those below the prioritised folder are kept apart and taken before the rest.
struct WorkQueue {
    struct Job {
        let id: NodeID
        /// The child of the root that this folder is in, and 0 for the root itself.
        let top: NodeID
        let path: [UInt8]
    }

    private var rest: [Job] = []
    private var first: [Job] = []
    /// Folders queued or being listed, for each child of the root.
    private var open: [NodeID: Int] = [:]
    private(set) var priority: NodeID?
    /// The children of the root with nothing left to read.
    private(set) var finished: Set<NodeID> = []

    var isEmpty: Bool { rest.isEmpty && first.isEmpty }

    /// `urgent` says that the folders lie below the prioritised one.
    mutating func push(_ jobs: [Job], urgent: Bool = false) {
        for job in jobs where job.top != 0 { open[job.top, default: 0] += 1 }
        if urgent { first.append(contentsOf: jobs) } else { rest.append(contentsOf: jobs) }
    }

    mutating func pop() -> Job? { first.popLast() ?? rest.popLast() }

    /// A listing is over, after whatever it found was pushed.
    mutating func done(_ job: Job) {
        guard let count = open[job.top] else { return }
        open[job.top] = count > 1 ? count - 1 : nil
        if count == 1 { finished.insert(job.top) }
    }

    /// Sorts the queue once, so that taking from it stays cheap.
    mutating func prioritize(_ folder: NodeID?, isWithin: (NodeID) -> Bool) {
        priority = folder
        var (urgent, others) = ([Job](), [Job]())
        for job in rest + first {
            if folder != nil && isWithin(job.id) { urgent.append(job) } else { others.append(job) }
        }
        (first, rest) = (urgent, others)
    }
}
