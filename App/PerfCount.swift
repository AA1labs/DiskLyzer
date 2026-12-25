/// Counts drawing in debug builds, so that tests can show what a moving pointer costs.
enum PerfCount {
    #if DEBUG
    nonisolated(unsafe) static var baseDraws = 0
    nonisolated(unsafe) static var rowUpdates = 0
    #endif

    static func baseDraw() {
        #if DEBUG
        baseDraws += 1
        #endif
    }

    static func rowUpdate() {
        #if DEBUG
        rowUpdates += 1
        #endif
    }
}
