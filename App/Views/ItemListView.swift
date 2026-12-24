import AppKit
import DiskEngine
import DiskInsight
import SwiftUI

struct ItemListView: View {
    @Bindable var model: AppModel
    /// Changing it rebuilds the list, which puts it back at the top.
    @State private var generation = 0
    @State private var userScrolled = false
    @State private var isPointerOver = false
    @State private var scrollMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Show", selection: $model.tab) {
                ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                    Text(tab == .problems ? "Problems (\(model.map.problems.count))" : tab.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            Divider().overlay(Palette.separator)
            list
                .id(generation)
                .onHover { isPointerOver = $0 }
            if model.navigation.current == 0, let space = model.space {
                SpaceFooter(space: space, isComplete: model.isComplete)
            }
        }
        .onChange(of: model.map.node) {
            userScrolled = false
            generation += 1
        }
        .onChange(of: model.map.isComplete) {
            if model.map.isComplete && !userScrolled { generation += 1 }
        }
        .onAppear { watchScrolling() }
        .onDisappear {
            scrollMonitor.map(NSEvent.removeMonitor)
            scrollMonitor = nil
        }
    }

    private func watchScrolling() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            if isPointerOver { userScrolled = true }
            return event
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.map.info.map(model.title) ?? "")
                .font(.system(size: 22, weight: .light))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(model.map.info.map { Format.bytes($0.bytes) } ?? "")
                .font(.system(size: 22, weight: .light))
        }
        .padding(14)
    }

    private var list: some View {
        List(selection: $model.selection) {
            if model.tab == .all { contents } else { problems }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: NodeID.self) { ids in
            if let id = ids.first { NodeMenu(model: model, id: id) }
        } primaryAction: { ids in
            if let id = ids.first { open(id) }
        }
    }

    private var colors: [NodeID: Color] {
        Dictionary(model.map.layout.blocks.filter { $0.depth == 1 }.compactMap { block in
            block.node.map { ($0, Palette.color(block)) }
        }, uniquingKeysWith: { first, _ in first })
    }

    @ViewBuilder private var contents: some View {
        let colors = colors
        ForEach(model.map.children.filter { $0.bytes > 0 }) { info in
            row(info, color: colors[info.id] ?? Palette.smaller, detail: nil)
        }
        if model.map.looseBytes > 0 {
            SummaryRow(title: "smaller objects", bytes: model.map.looseBytes, color: Palette.smaller)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var problems: some View {
        if model.map.problems.isEmpty {
            Text(model.isComplete ? "No flagged folders here." : "Flags are final when the scan ends.")
                .foregroundStyle(.secondary)
        }
        ForEach(model.map.problems) { info in
            let kind = info.assessment?.category?.label ?? "Folder"
            row(info, color: info.assessment?.verdict.tint ?? .secondary,
                detail: "\(kind), changed \(Format.age(info.modified))")
        }
    }

    private func row(_ info: NodeInfo, color: Color, detail: String?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(info.name).lineLimit(1).truncationMode(.middle)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 6)
            if info.isIncomplete {
                Image(systemName: "eye.slash").foregroundStyle(.secondary)
                    .accessibilityLabel("Partly unreadable")
                    .help(CollectRefusal.incomplete.errorDescription ?? "")
            }
            if let assessment = info.assessment {
                if assessment.verdict == .keep {
                    Image(systemName: assessment.verdict.symbol).foregroundStyle(.secondary)
                        .accessibilityLabel(assessment.verdict.title)
                        .help("Keep. " + assessment.reason)
                } else {
                    VerdictBadge(verdict: assessment.verdict)
                }
            }
            Text(Format.bytes(info.bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .listRowSeparator(.hidden)
        .contentShape(Rectangle())
        .listRowBackground(model.hovered == "\(info.id)" ? Color.white.opacity(0.08) : Color.clear)
        .onHover { inside in
            if inside { model.hovered = "\(info.id)" } else if model.hovered == "\(info.id)" { model.hovered = nil }
        }
        .itemProvider { DragPayload.provider(for: info.id) }
        .accessibilityElement(children: .combine)
        .tag(info.id)
    }

    private func open(_ id: NodeID) {
        if model.snapshot?.info(id)?.kind == .folder { model.enter(id) } else { model.askAbout(id) }
    }
}

/// Volume space that is not in the tree, pinned under the list.
private struct SpaceFooter: View {
    let space: VolumeSpace
    let isComplete: Bool

    var body: some View {
        VStack(spacing: 4) {
            Divider().overlay(Palette.separator)
            if isComplete && space.hidden > 0 {
                SummaryRow(title: "hidden space", bytes: space.hidden, color: Palette.hidden)
            }
            if space.volume.free > 0 {
                SummaryRow(title: "free space", bytes: space.volume.free, color: Palette.free)
            }
            if space.volume.freeWithPurgeable > 0 {
                SummaryRow(title: "free plus purgeable", bytes: space.volume.freeWithPurgeable, color: Palette.free)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

private struct SummaryRow: View {
    let title: String
    let bytes: UInt64
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(Format.bytes(bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .selectionDisabled()
        .accessibilityElement(children: .combine)
    }
}
