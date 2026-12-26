import DiskEngine
import Foundation

/// What is said under the animation while something is scanned, checked or removed.
struct Analysing: Equatable {
    let kind: FinKind
    let title: String
    /// Zero while no size is known.
    var bytes: UInt64 = 0
    var note = "found"
    /// A number of things, where that and not a size is what has been found.
    var tally: String?
    /// How far it is in words, which is only spoken.
    var count: String?
    /// The share done. Nil while the total is not known.
    var fraction: Double?

    init(_ kind: FinKind, title: String, bytes: UInt64 = 0, note: String = "found", tally: String? = nil,
         count: String? = nil, fraction: Double? = nil) {
        (self.kind, self.title, self.bytes, self.note) = (kind, title, bytes, note)
        (self.tally, self.count, self.fraction) = (tally, count, fraction)
    }

    static func fraction(_ done: Int, of total: Int) -> Double? {
        guard total > 0 else { return nil }
        return min(max(Double(done) / Double(total), 0), 1)
    }

    /// "7 of 24", or "4 of 9 items" with a noun.
    static func position(_ number: Int, of total: Int, _ noun: String? = nil) -> String? {
        guard total > 0 else { return nil }
        let all = noun.map { Format.count(total, $0) } ?? total.formatted()
        return "\(min(max(number, 0), total).formatted()) of \(all)"
    }

    var figure: String? { bytes > 0 ? Format.bytes(bytes) : tally }

    var spokenValue: String {
        let size = bytes > 0 ? "\(Format.bytes(bytes)) \(note)" : nil
        return [count, size].compactMap { $0 }.joined(separator: ", ")
    }

    var spoken: String { [title, spokenValue].filter { !$0.isEmpty }.joined(separator: ", ") }
}

extension AppModel.ScanProgress {
    func analysing(name: String) -> Analysing {
        let share = gauge.percent.map { "about \($0)% of used space" }
        let found = [Format.count(items, "item"), share].compactMap { $0 }.joined(separator: ", ")
        return Analysing(.scan, title: "Scanning \(name)", bytes: bytes, count: found, fraction: gauge.share)
    }
}

extension QuickCleanModel {
    var checking: Analysing {
        let done = search?.done ?? 0
        let total = search?.total ?? 0
        return Analysing(.quickClean, title: "Checking caches", bytes: foundBytes,
                         count: Analysing.position(done + 1, of: total) ?? "Listing places",
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension QuickCleanModel.Removing {
    var analysing: Analysing {
        Analysing(.trash, title: "Removing", count: Analysing.position(number, of: total),
                  fraction: Analysing.fraction(number - 1, of: total))
    }
}

extension SweepModel {
    var checking: Analysing {
        let done = progress?.done ?? 0
        let total = progress?.total ?? 0
        let unknown = done > 0 ? "Looked at \(Format.count(done, "item"))"
            : kind == .leftovers ? "Looking for installed apps" : "Looking"
        return Analysing(kind == .leftovers ? .leftovers : .installers,
                         title: "Looking for \(kind.title.lowercased())", bytes: foundBytes,
                         count: Analysing.position(done + 1, of: total) ?? unknown,
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension DuplicatesModel {
    var checking: Analysing {
        let done = progress?.filesDone ?? 0
        let total = progress?.filesTotal ?? 0
        return Analysing(.duplicates, title: "Comparing files", bytes: rows.reduce(0) { $0 + $1.freeable },
                         count: Analysing.position(done, of: total, "file") ?? "Listing files",
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension LargeFilesModel {
    var checking: Analysing { Analysing(.largeFiles, title: "Finding large files") }
}

extension UninstallModel {
    /// What the first opening shows: the apps being read, then measured.
    var reading: Analysing {
        if !isLoading && !apps.isEmpty { return measuring }
        let apps = earlyPaths.isEmpty ? nil : Format.count(earlyPaths.count, "app")
        return Analysing(.applications, title: "Reading applications", tally: apps, count: apps)
    }

    private var measuring: Analysing {
        Analysing(.applications, title: "Measuring applications",
                  bytes: self.apps.reduce(0) { $0 + (sizes[$1.path] ?? 0) },
                  count: Analysing.position(measured, of: self.apps.count),
                  fraction: Analysing.fraction(measured, of: self.apps.count))
    }
}

extension TrashProgress {
    var analysing: Analysing {
        Analysing(.trash, title: "Emptying the Trash", bytes: freedBytes, note: "freed",
                  count: Analysing.position(done, of: total, "item"), fraction: Analysing.fraction(done, of: total))
    }
}
