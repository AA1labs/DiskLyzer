import Foundation
import SwiftUI

/// When a list was made, to show its age and to tell what happened since.
struct CheckTime: Equatable {
    let date = Date.now
    private let instant = ContinuousClock.now

    func isAfter(_ other: ContinuousClock.Instant?) -> Bool { other.map { instant > $0 } ?? true }
}

enum FileCheck {
    /// Whether something is at `path`, without following a link.
    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 || errno != ENOENT
    }
}

/// How old a kept list is. Keeps up while the screen stays open.
struct CheckAge: View {
    let time: CheckTime?

    var body: some View {
        if let time {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text("Checked \(Format.age(time.date))").foregroundStyle(Palette.secondary)
            }
        }
    }
}
