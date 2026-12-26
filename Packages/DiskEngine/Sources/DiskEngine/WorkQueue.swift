/// The folders still to be listed. The root's folders are served in turn, so that each grows from
/// the start, and each is read depth first, which keeps the queue small. The folders below the
/// prioritised one are kept apart and taken before the rest.
struct WorkQueue {
    struct Job {
        let id: NodeID
        /// The child of the root that this folder is in, and 0 for the root itself.
        let top: NodeID
        let path: [UInt8]
        /// The folder in the scan being built upon, if this is the same one.
        var old: NodeID?
    }

    private var rest: Turns
    private var first: [Job] = []
    /// Folders queued or being listed, for each child of the root.
    private var open: [NodeID: Int] = [:]
    private(set) var priority: NodeID?
    /// The children of the root with nothing left to read.
    private(set) var finished: Set<NodeID> = []

    var isEmpty: Bool { rest.isEmpty && first.isEmpty }

    /// `turn` is how many folders one child of the root gets in a row. More than one, because
    /// reading neighbours one after another is faster than jumping between them.
    init(turn: Int = 64) { rest = Turns(turn: turn) }

    /// `urgent` says that the folders lie below the prioritised one.
    mutating func push(_ jobs: [Job], urgent: Bool = false) {
        for job in jobs {
            if job.top != 0 { open[job.top, default: 0] += 1 }
            if urgent { first.append(job) } else { rest.push(job) }
        }
    }

    mutating func pop() -> Job? { first.popLast() ?? rest.pop() }

    /// A listing is over, after whatever it found was pushed.
    mutating func done(_ job: Job) {
        guard let count = open[job.top] else { return }
        open[job.top] = count > 1 ? count - 1 : nil
        if count == 1 { finished.insert(job.top) }
    }

    /// Sorts the queue once, so that taking from it stays cheap.
    mutating func prioritize(_ folder: NodeID?, isWithin: (NodeID) -> Bool) {
        priority = folder
        let queued = rest.drain() + first
        first = []
        for job in queued {
            if folder != nil && isWithin(job.id) { first.append(job) } else { rest.push(job) }
        }
    }
}

/// One stack for each child of the root, taken from in turns. The first turn of each is a single
/// folder, so that all of them have started before any is read further.
private struct Turns {
    private let turn: Int
    private var stacks: [NodeID: [WorkQueue.Job]] = [:]
    /// The stacks still to be served in this round, the next one last.
    private var round: [NodeID] = []
    /// The stacks of the next round, in the order they are to be served.
    private var later: [NodeID] = []
    /// The stack whose turn it is, and how many more folders it may give.
    private var serving: NodeID?
    private var left = 0
    private var started: Set<NodeID> = []

    init(turn: Int) { self.turn = turn }

    var isEmpty: Bool { stacks.isEmpty }

    mutating func push(_ job: WorkQueue.Job) {
        if stacks[job.top] == nil && job.top != serving { later.append(job.top) }
        stacks[job.top, default: []].append(job)
    }

    mutating func pop() -> WorkQueue.Job? {
        if let serving, let job = take(serving) { return job }
        endTurn()
        if round.isEmpty {
            round = later.reversed()
            later.removeAll(keepingCapacity: true)
        }
        guard let top = round.popLast() else { return nil }
        serving = top
        left = started.insert(top).inserted ? 1 : turn
        return take(top)
    }

    /// Empties the stacks and returns every job, each stack from its bottom.
    mutating func drain() -> [WorkQueue.Job] {
        let order = (serving.map { [$0] } ?? []) + round.reversed() + later
        let jobs = order.flatMap { stacks[$0] ?? [] }
        (stacks, round, later, serving, left) = ([:], [], [], nil, 0)
        return jobs
    }

    /// The next folder of the stack whose turn it is, which ends with its last one.
    private mutating func take(_ top: NodeID) -> WorkQueue.Job? {
        guard let job = stacks[top]?.popLast() else { return nil }
        if stacks[top]?.isEmpty == true { stacks[top] = nil }
        left -= 1
        if left == 0 { endTurn() }
        return job
    }

    private mutating func endTurn() {
        if let serving, stacks[serving] != nil { later.append(serving) }
        (serving, left) = (nil, 0)
    }
}
