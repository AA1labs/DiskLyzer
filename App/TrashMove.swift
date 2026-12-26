/// Items on their way to the Trash, or back.
struct TrashMove: Equatable {
    let items: Int
    let bytes: UInt64
    var isUndo = false
    /// How many of the steps are over. A single step says nothing about how far it is.
    var done = 0
    var steps = 1
    /// What is moving now, if it is worth naming.
    var name: String?

    private var title: String {
        if isUndo { return "Putting back" }
        return name.map { "Moving \(DisplayText.escaped($0))" } ?? "Moving to Trash"
    }

    var analysing: Analysing {
        Analysing(.trash, title: title, bytes: bytes,
                  note: isUndo ? "to put back" : "to move", count: Format.count(items, "item"),
                  fraction: steps > 1 ? Analysing.fraction(done, of: steps) : nil)
    }
}
