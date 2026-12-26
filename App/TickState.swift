/// How much of what Select All covers is ticked.
enum TickState: String {
    case none, some, all

    init(ticked: Int, of total: Int) {
        self = ticked == 0 ? .none : ticked < total ? .some : .all
    }
}
