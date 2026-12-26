import DiskEngine
import Foundation

/// What the big animation says while something is checked or removed.
struct Analysing: Equatable {
    let title: String
    /// Zero while no size is known.
    var bytes: UInt64 = 0
    var note = "found"
    /// Where it is now. It changes too often to be spoken.
    var place: String?
    /// False where there is never a place, so that no empty line is left for one.
    var hasPlaces = true
    var count: String?
    /// The share done. Nil while the total is not known.
    var fraction: Double?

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

    var figure: String? { bytes > 0 ? Format.bytes(bytes) : nil }

    var spoken: String {
        [title, count, figure.map { "\($0) \(note)" }].compactMap { $0 }.joined(separator: ", ")
    }
}

extension QuickCleanModel {
    var checking: Analysing {
        let done = search?.done ?? 0
        let total = search?.total ?? 0
        let place = search?.current.map { $0 == "Trash" ? $0 : "~/" + $0 }
        return Analysing(title: "Checking caches", bytes: foundBytes, place: place.map(DisplayText.escaped),
                         count: Analysing.position(done + 1, of: total) ?? "Listing places",
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension QuickCleanModel.Removing {
    var analysing: Analysing {
        Analysing(title: "Removing", place: DisplayText.escaped(name), count: Analysing.position(number, of: total),
                  fraction: Analysing.fraction(number - 1, of: total))
    }
}

extension SweepModel {
    var checking: Analysing {
        let done = progress?.done ?? 0
        let total = progress?.total ?? 0
        let unknown = done > 0 ? "Looked at \(Format.count(done, "item"))"
            : kind == .leftovers ? "Looking for installed apps" : "Looking"
        return Analysing(title: "Looking for \(kind.title.lowercased())", bytes: foundBytes,
                         place: progress?.current.map { DisplayText.escaped(($0 as NSString).abbreviatingWithTildeInPath) },
                         count: Analysing.position(done + 1, of: total) ?? unknown,
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension DuplicatesModel {
    var checking: Analysing {
        let done = progress?.filesDone ?? 0
        let total = progress?.filesTotal ?? 0
        let groups = Format.count(rows.count, "group")
        return Analysing(title: "Comparing files", bytes: rows.reduce(0) { $0 + $1.freeable },
                         place: "\(groups) so far, \(Format.bytes(progress?.bytesRead ?? 0)) read",
                         count: Analysing.position(done, of: total, "file") ?? "Listing files",
                         fraction: Analysing.fraction(done, of: total))
    }
}

extension UninstallModel {
    var reading: Analysing {
        Analysing(title: "Reading applications", hasPlaces: false,
                  count: earlyPaths.isEmpty ? nil : Format.count(earlyPaths.count, "app"))
    }
}

extension TrashProgress {
    var analysing: Analysing {
        Analysing(title: "Emptying the Trash", bytes: freedBytes, note: "freed", hasPlaces: false,
                  count: Analysing.position(done, of: total, "item"), fraction: Analysing.fraction(done, of: total))
    }
}
