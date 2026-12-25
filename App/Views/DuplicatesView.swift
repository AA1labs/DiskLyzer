import DiskEngine
import SwiftUI

/// Identical files at or below the folder shown. Nothing is read until asked.
struct DuplicatesView: View {
    let model: AppModel

    private var duplicates: DuplicatesModel { model.duplicates }

    var body: some View {
        if duplicates.phase == .idle {
            intro
        } else {
            VStack(spacing: 0) {
                header
                Divider().overlay(Palette.separator)
                if duplicates.rows.isEmpty {
                    empty.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
                footer
            }
        }
    }

    private var intro: some View {
        VStack(spacing: 12) {
            Text("Find Duplicates").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            Text("This reads the contents of files in this folder to compare them, only on this Mac. "
                 + "It may take a while.")
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Find Duplicates") { model.findDuplicates() }.buttonStyle(.appProminent)
        }
        .frame(maxWidth: 420)
        .padding(20)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
                Spacer()
                if duplicates.phase == .searching {
                    Button("Stop") { duplicates.stop() }.accessibilityLabel("Stop searching")
                } else {
                    Button("Search Again") { model.findDuplicates() }.disabled(duplicates.isMoving)
                }
            }
            if duplicates.phase == .searching { progress }
            if let skips { Text(skips).font(.caption).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true) }
        }
        .padding(14)
    }

    private var title: String {
        let found = Format.count(duplicates.rows.count, "group")
        return switch duplicates.phase {
        case .searching: "Looking for duplicates, \(found) so far"
        case .stopped: "Stopped, \(found) found"
        default: "\(found) of duplicates"
        }
    }

    private var progress: some View {
        let now = duplicates.progress
        return VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: Double(now?.filesDone ?? 0), total: Double(max(now?.filesTotal ?? 1, 1)))
                .accessibilityLabel("Search progress")
            Text("\(now?.filesDone ?? 0) of \(Format.count(now?.filesTotal ?? 0, "file")) compared, "
                 + "\(Format.bytes(now?.bytesRead ?? 0)) read")
                .font(.caption).monospacedDigit().foregroundStyle(Palette.secondary)
        }
    }

    private var skips: String? {
        guard let skipped = duplicates.skipped else { return nil }
        let parts = [
            (skipped.changed, "changed"), (skipped.unreadable, "unreadable"), (skipped.cloudOnly, "only in iCloud"),
            (skipped.excluded, "left out because in apps, projects, caches or Library"),
        ].filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)" }
        return parts.isEmpty ? nil : "Skipped files: " + parts.joined(separator: ", ")
    }

    @ViewBuilder private var empty: some View {
        if duplicates.phase == .searching {
            Text("Nothing identical found yet.").foregroundStyle(Palette.secondary)
        } else {
            Text("No duplicates found among files of about 1 MB or more.").foregroundStyle(Palette.secondary)
        }
    }

    private var list: some View {
        // Not a List, whose rows do not grow when a caption appears.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(duplicates.rows) { DuplicateGroupView(model: model, row: $0) }
            }
            .padding(14)
        }
    }

    private var footer: some View {
        let count = duplicates.ticked.count
        let inTrash = model.duplicatesInTrash
        return VStack(alignment: .leading, spacing: 4) {
            Divider().overlay(Palette.separator)
            HStack(spacing: 8) {
                if !inTrash.isEmpty { TrashReminder() }
                Spacer()
                if duplicates.isMoving { ProgressView().controlSize(.small).accessibilityLabel("Checking and moving") }
                if !inTrash.isEmpty {
                    Button("Undo All") { Task { await model.undo(inTrash) } }
                        .accessibilityLabel("Undo moving duplicates to Trash")
                }
                Button("Move \(count) to Trash") { Task { await model.moveDuplicates() } }
                    .buttonStyle(.appProminent)
                    .disabled(count == 0 || duplicates.isMoving || model.collector.stage != .idle)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
    }
}

private struct DuplicateGroupView: View {
    let model: AppModel
    let row: DuplicateRow

    var body: some View {
        // No stack around these, so that the copies of a large group are made as they are needed.
        Group {
            heading
            ForEach(row.copies) { DuplicateCopyLine(model: model, row: row, copy: $0) }
            if let note = model.duplicates.notes[row.id] {
                Label(DisplayText.escaped(note), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(Palette.separator).padding(.vertical, 6)
        }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text("\(Format.bytes(row.group.size)) each, "
                     + "\(row.group.isUpperBound ? "up to " : "")\(Format.bytes(row.freeable)) can be freed")
                    .font(.caption).foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Keep newest") { model.keep(newest: true, in: row) }
                .accessibilityLabel("Keep the newest copy of \(row.title), tick the others")
            Button("Keep oldest") { model.keep(newest: false, in: row) }
                .accessibilityLabel("Keep the oldest copy of \(row.title), tick the others")
        }
        .controlSize(.small)
        .disabled(model.duplicates.isMoving)
    }
}

private struct DuplicateCopyLine: View {
    let model: AppModel
    let row: DuplicateRow
    let copy: DuplicateCopy

    private var name: String { DisplayText.escaped(copy.name) }

    var body: some View {
        let state = model.copyState(copy)
        let isLast = model.isLastCopy(copy, in: row)
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { model.duplicates.ticked.contains(copy.id) },
                                 set: { _ in model.toggleCopy(copy.id, in: row) })) {
                details(state, isLast: isLast)
            }
            .toggleStyle(.rowCheckbox)
            .disabled(state != .available || isLast || model.duplicates.isMoving)
            if case .inTrash(let canUndo) = state {
                Button("Undo") { Task { await model.undo([copy.id]) } }
                    .controlSize(.small)
                    .disabled(!canUndo)
                    .accessibilityLabel("Undo moving \(name) to Trash")
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            NodeMenu(model: model, id: copy.id, finderFirst: true, blocked: copy.refusal,
                     trash: { Task { await model.moveDuplicate(copy.id, in: row) } }, allowsCollect: false)
        }
        .onTapGesture(count: 2) {
            if let path = model.snapshot?.path(of: copy.id) { SystemActions.reveal(path) }
        }
    }

    private func details(_ state: RowState, isLast: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1).truncationMode(.middle).strikethrough(state.isGone)
                Text(DisplayText.escaped(copy.location))
                    .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                if let note = note(state, isLast: isLast) {
                    Text(note).font(.caption).foregroundStyle(Palette.secondary)
                }
            }
            Spacer(minLength: 6)
            Text(copy.modified.formatted(date: .abbreviated, time: .omitted))
                .font(.callout).foregroundStyle(Palette.secondary).fixedSize()
        }
    }

    private func note(_ state: RowState, isLast: Bool) -> String? {
        if let error = model.removal.errors[copy.id] { return DisplayText.escaped(error) }
        switch state {
        case .refused(let reason): return reason
        case .inTrash: return "In the Trash"
        case .deleted, .removed: return "Removed"
        case .working: return "Checking"
        case .available: return isLast ? "Last copy, kept" : nil
        }
    }
}
