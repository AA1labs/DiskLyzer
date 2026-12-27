import DiskEngine
import Foundation

/// What one app has of one kind, or one of the fixed places.
struct QuickCleanRow: Identifiable, Sendable {
    static let unknownWarning = "DiskLyzer cannot tell which app uses this. Quit your apps first."

    let id: String
    let name: String
    let guide: QuickCleanGuide
    let kind: QuickCleanKind
    let lock: QuickCleanLock?
    let appPath: String?
    /// The home folder as the search resolved it.
    private let home: String
    private(set) var items: [QuickCleanItem]
    /// One item for each set of owners, which is all that tells whether the row is in use.
    private(set) var uses: [QuickCleanItem]
    private(set) var isIdentified: Bool
    private(set) var bytes: UInt64
    private(set) var fileCount: Int
    private(set) var modified: Date?

    static func id(for item: QuickCleanItem) -> String {
        let owner = item.kind == .tool ? item.item.path : item.group
        return "\(item.kind)\(item.lock == nil ? "" : "-locked"):\(owner)"
    }

    init(_ item: QuickCleanItem, home: String) {
        let known = item.location.flatMap { QuickCleanGuide.safe[$0] }
        let name = known?.title ?? item.appName ?? item.groupName ?? item.folderName
        (id, self.name, kind, lock, appPath) = (Self.id(for: item), name, item.kind, item.lock, item.appPath)
        guide = known ?? .other(DisplayText.escaped(name), item: item)
        self.home = home
        (items, uses, isIdentified) = ([item], [item], item.isIdentified)
        (bytes, fileCount, modified) = (item.bytes, item.fileCount, item.modified)
    }

    mutating func add(_ item: QuickCleanItem) {
        items.append(item)
        if !uses.contains(where: {
            $0.owners == item.owners && $0.names == item.names && $0.runningApp == item.runningApp
        }) {
            uses.append(item)
        }
        isIdentified = isIdentified && item.isIdentified
        bytes += item.bytes
        fileCount += item.fileCount
        modified = [modified, item.modified].compactMap { $0 }.max()
    }

    /// The row with only the items to keep. Nil if none are left.
    func keeping(_ keep: (QuickCleanItem) -> Bool) -> QuickCleanRow? {
        let left = items.filter(keep)
        if left.count == items.count { return self }
        guard let first = left.first else { return nil }
        var row = QuickCleanRow(first, home: home)
        for item in left.dropFirst() { row.add(item) }
        return row
    }

    /// The folders it covers. For log files, those that hold them.
    var folders: [String] {
        guard kind == .log else { return items.map(\.item.path) }
        return Set(items.map { ($0.item.path as NSString).deletingLastPathComponent }).sorted()
    }

    /// Only then can an assistant be let in to read.
    var isOneFolder: Bool { kind != .log && items.count == 1 }

    /// The folders as written from the home folder, no more than eight of them.
    func location(separator: String = "\n") -> String {
        let all = folders
        let shown = all.prefix(8).map { path in
            path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        }.joined(separator: separator)
        return all.count > 8 ? shown + "\(separator)and \(all.count - 8) more" : shown
    }
}

extension QuickCleanKind {
    /// The order of the sections.
    static let sections: [QuickCleanKind] = [.tool, .webCache, .appCache, .log]

    var title: String {
        switch self {
        case .tool: "Developer files"
        case .webCache: "Web caches"
        case .appCache: "App caches"
        case .log: "Old logs"
        }
    }

    var explanation: String {
        switch self {
        case .tool: "Tools make these again when they need them."
        case .webCache: "Apps download these again. Some may lose pages saved for offline use."
        case .appCache: "Apps usually make these again, but some may sign you out or lose offline downloads."
        case .log: "Log files older than 30 days. Keep them if you are looking into a problem."
        }
    }

    var verdict: Verdict { self == .tool ? .safe : .checkFirst }
    /// What one of a row's items is.
    var itemNoun: String { self == .log ? "file" : "folder" }
}

/// What is about to be deleted for good, as the user is asked about it.
struct QuickCleanConfirmation {
    let safe: [QuickCleanRow]
    /// Everything to check first.
    let caches: [QuickCleanRow]
    var rows: [QuickCleanRow] { safe + caches }
    var bytes: UInt64 { rows.reduce(0) { $0 + $1.bytes } }
    /// Names what no app is known for. Nil when there is nothing like that.
    var unknownAppWarning: String? {
        let names = rows.filter { !$0.isIdentified }.map { DisplayText.escaped($0.name) }
        guard let first = names.first else { return nil }
        let more = names.count > 1 ? " and \(names.count - 1) more" : ""
        return "DiskLyzer cannot tell which app uses \(first)\(more). Quit your apps first."
    }
}

struct QuickCleanOutcome {
    struct Failure: Identifiable {
        let id: String
        let name: String
        let reason: String
    }

    let title: String
    let removed: Int
    let failures: [Failure]
}

/// What a search is told about this Mac.
struct QuickCleanQuery: Sendable {
    let running: Set<String>
    /// Names of the running apps and their executables.
    let names: Set<String>
    let includesContainers: Bool
}

extension QuickCleanSkip {
    var text: String {
        switch self {
        case .link: "It is a link"
        case .cloudOnly: "Its contents are only in iCloud"
        case .otherVolume: "It is on another disk"
        case .protected: "It holds something protected, such as a Git repository"
        case .incomplete: "Parts of it could not be read"
        }
    }
}
