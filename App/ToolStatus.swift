/// What a tool on the start screen says about itself. It comes only from checks already run.
enum ToolStatus: Equatable {
    case blank, notChecked, checking, notFinished
    case found(UInt64), nothingFound
    case trash(UInt64), unreadable
    case scanFirst, afterScan

    var text: String {
        switch self {
        case .blank: ""
        case .notChecked: "Not checked"
        case .checking: "Checking"
        case .notFinished: "Not finished"
        case .found(let bytes): "\(Format.bytes(bytes)) found"
        case .nothingFound: "Nothing found"
        case .trash(let bytes): bytes == 0 ? "Empty" : Format.bytes(bytes)
        case .unreadable: "Not readable"
        case .scanFirst: "Scan first"
        case .afterScan: "After the scan"
        }
    }

    /// A search that lists `count` things of `bytes` together.
    static func search(started: Bool, running: Bool, complete: Bool, count: Int, bytes: UInt64) -> ToolStatus {
        if !started { return .notChecked }
        if running { return .checking }
        if !complete { return .notFinished }
        return count == 0 ? .nothingFound : .found(bytes)
    }
}

/// The size of the Trash as it was last seen. Nil bytes if it could not be read.
struct TrashLook: Equatable {
    let bytes: UInt64?
    let at = ContinuousClock.now
}

extension AppModel {
    func status(of tool: Tool) -> ToolStatus {
        switch tool {
        case .quickClean: quickStatus
        case .trash: trashStatus
        case .installers: status(of: installers)
        case .leftovers: status(of: leftovers)
        case .applications: .blank
        case .largeFiles, .duplicates:
            scanning != nil ? .afterScan : finishedScan == nil ? .scanFirst : .blank
        }
    }

    private var quickStatus: ToolStatus {
        let rows = quick.safeRows + quick.cacheRows
        return .search(started: quick.task != nil, running: quick.isFinding,
                       complete: quick.summary != nil && !quick.wasStopped,
                       count: rows.count, bytes: rows.reduce(0) { $0 + $1.item.bytes })
    }

    private func status(of list: SweepModel) -> ToolStatus {
        .search(started: list.task != nil, running: list.isFinding, complete: list.hasFinished,
                count: list.items.count, bytes: list.foundBytes)
    }

    /// A size seen before the app last moved something to or from the Trash is not shown.
    private var trashStatus: ToolStatus {
        let looks = [quick.trashLook, trash.look].compactMap { $0 }
        guard let newest = looks.max(by: { $0.at < $1.at }) else { return .notChecked }
        let moves = [trashMovedAt, uninstall.trashMovedAt, leftovers.trashMovedAt, installers.trashMovedAt]
        if let moved = moves.compactMap({ $0 }).max(), moved >= newest.at { return .notChecked }
        return newest.bytes.map(ToolStatus.trash) ?? .unreadable
    }
}
