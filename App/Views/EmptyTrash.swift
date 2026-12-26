import DiskEngine
import SwiftUI

/// Opens the question. Nothing is deleted by pressing it.
struct EmptyTrashButton: View {
    let model: AppModel

    var body: some View {
        Button("Empty Trash...") { Task { await model.trash.ask() } }
            .disabled(model.isRemoving)
    }
}

/// The question, the progress and the result, over the whole window so that nothing else moves
/// to or from the Trash meanwhile.
struct EmptyTrashSheet: View {
    static let otherDrives = "Trash on other drives is not emptied."

    let trash: TrashModel

    var body: some View {
        content
            .padding(20)
            .frame(width: 480, alignment: .leading)
            .presentationBackground(Palette.sheet)
            .interactiveDismissDisabled(trash.isEmptying)
    }

    @ViewBuilder private var content: some View {
        switch trash.stage {
        case .idle: EmptyView()
        case .looking: looking
        case .confirming(let contents):
            if contents.entries.isEmpty { message("The Trash is empty.") } else { question(contents) }
        case .emptying(let now): progress(now)
        case .done(let report): result(report)
        case .failed(let why): failure(why)
        case .confirmingFinder: finderQuestion
        case .finderEmptying: finderWait
        case .finderDone(let why): finderResult(why)
        }
    }

    private var looking: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Looking in the Trash")
            Spacer()
            Button("Cancel") { trash.cancel() }.keyboardShortcut(.cancelAction)
        }
    }

    private func question(_ contents: TrashContents) -> some View {
        PermanentConfirm(
            question: "Delete everything in the Trash: \(Format.count(contents.entries.count, "item")), "
                + "\(Format.bytes(contents.bytes))?",
            action: "Empty Trash",
            confirm: { Task { await trash.confirm() } }, cancel: { trash.cancel() }) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(contents.entries.prefix(5)) { entry in
                        HStack {
                            Text(DisplayText.escaped(entry.name)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(Format.bytes(entry.bytes)).monospacedDigit()
                        }
                    }
                    if contents.entries.count > 5 {
                        Text("and \((contents.entries.count - 5).formatted()) more")
                            .foregroundStyle(Palette.secondary)
                    }
                    Text("Everything in the Trash goes, including things put there by other apps. "
                         + Self.otherDrives)
                        .font(.callout).foregroundStyle(Palette.secondary).padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
    }

    private func progress(_ now: TrashProgress) -> some View {
        AnalysingView(now: now.analysing, delay: .zero) { trash.stop() }
            .accessibilityHint("Stops after the current item")
            .frame(maxWidth: .infinity)
    }

    private func result(_ report: TrashReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Freed \(Format.bytes(report.freedBytes))").font(.title.weight(.light))
                .accessibilityAddTraits(.isHeader)
            Text("Deleted \(Format.count(report.removed, "item"))."
                 + (report.stopped ? " Stopped, so the rest stays in the Trash." : ""))
            if report.arrived > 0 {
                Text("Arrived after you were asked, so left in the Trash: \(report.arrived).")
            }
            if !report.otherKept.isEmpty { kept(report.otherKept) }
            if report.offersFinder {
                NeedsFinder(report: report, trash: trash).padding(.top, 10)
            } else {
                Text(Self.otherDrives).font(.caption).foregroundStyle(Palette.secondary)
                close
            }
        }
    }

    private var finderQuestion: some View {
        PermanentConfirm(
            question: "Empty all of the Trash with Finder?", action: "Empty All Trash",
            confirm: { Task { await trash.confirmFinder() } }, cancel: { trash.cancel() }) {
                Text("This empties ALL of the Trash, including on other disks, and cannot be undone. "
                     + "Finder may ask for your password.")
                    .fixedSize(horizontal: false, vertical: true)
            }
    }

    private var finderWait: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Finder is emptying the Trash")
        }
    }

    private func finderResult(_ why: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let why {
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if why == FinderError.notAllowed.errorDescription {
                    Button("Open Automation Settings") { SystemActions.openAutomationSettings() }
                }
            } else {
                Text("Finder emptied the Trash.").font(.title3.weight(.light))
            }
            close
        }
    }

    private func kept(_ items: [TrashReport.Kept]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Not deleted").fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        Label("\(DisplayText.escaped(item.name)): \(DisplayText.escaped(item.reason))",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(CGFloat(items.count) * 40, 180))
        }
    }

    private func failure(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
                .buttonStyle(LinkStyle())
            close
        }
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text).font(.title3.weight(.light))
            Text(Self.otherDrives).font(.caption).foregroundStyle(Palette.secondary)
            close
        }
    }

    private var close: some View {
        HStack {
            Spacer()
            Button("Close") { trash.cancel() }.keyboardShortcut(.defaultAction)
        }
    }
}
