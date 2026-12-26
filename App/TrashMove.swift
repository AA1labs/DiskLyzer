/// Items on their way to the Trash, or back.
struct TrashMove: Equatable {
    let items: Int
    let bytes: UInt64
    var isUndo = false
    /// How many of the steps are over. A single step says nothing about how far it is.
    var done = 0
    var steps = 1

    var analysing: Analysing {
        Analysing(.trash, title: isUndo ? "Putting back" : "Moving to Trash", bytes: bytes,
                  note: isUndo ? "to put back" : "to move", count: Format.count(items, "item"),
                  fraction: steps > 1 ? Analysing.fraction(done, of: steps) : nil)
    }
}
