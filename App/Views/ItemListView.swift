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
    /// The problem row whose first lines are under the pointer.
    @State private var headerUnderPointer: NodeID?
    @State private var clickMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Show", selection: $model.tab) {
                ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                    Text(tab == .problems && model.isComplete ? "Problems (\(model.map.problems.count))" : tab.rawValue)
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
                SpaceFooter(space: space)
            }
        }
        .onChange(of: model.map.node) {
            userScrolled = false
            generation += 1
        }
        .onChange(of: model.map.isComplete) {
            if model.map.isComplete && !userScrolled { generation += 1 }
        }
        .onAppear {
            watchScrolling()
            watchClicks()
        }
        .onDisappear {
            scrollMonitor.map(NSEvent.removeMonitor)
            scrollMonitor = nil
            clickMonitor.map(NSEvent.removeMonitor)
            clickMonitor = nil
        }
    }

    private func watchScrolling() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            if isPointerOver { userScrolled = true }
            return event
        }
    }

    /// A click on the selected row opens or closes its details. The list reports no selection
    /// change for it, and a tap gesture on the row would get in the way of selecting and dragging.
    private func watchClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if event.clickCount == 1, let id = headerUnderPointer, id == model.selection {
                model.toggleProblem(id)
            }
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
            Text(model.map.info.map { model.sizeText($0) } ?? "")
                .font(.system(size: 22, weight: .light))
                .lineLimit(1)
                .fixedSize()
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
                .accessibilityElement(children: .combine)
                .modifier(ItemRow(model: model, id: info.id))
        }
        if model.map.looseBytes > 0 {
            SummaryRow(title: "smaller objects", bytes: model.map.looseBytes, color: Palette.smaller)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var problems: some View {
        let rows = model.problemRows
        if rows.isEmpty {
            Text(model.isComplete ? "No flagged folders here." : "Problems are listed when the scan finishes.")
                .foregroundStyle(.secondary)
        }
        ForEach(rows) { info in
            summary(info)
                .modifier(ItemRow(model: model, id: info.id))
            // A row of its own, so that the selection colours the header and not the details.
            if let expanded = model.expandedProblem, expanded.item.id == info.id {
                ProblemDetail(model: model, problem: expanded)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            }
        }
    }

    private func summary(_ info: NodeInfo) -> some View {
        let kind = info.assessment?.category?.label ?? "Folder"
        let location = model.map.locations[info.id].map { " · " + DisplayText.escaped($0) } ?? ""
        return row(info, color: info.assessment?.verdict.tint ?? .secondary, detail: kind + location)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { headerUnderPointer = info.id }
                else if headerUnderPointer == info.id { headerUnderPointer = nil }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Show or hide details") {
                if model.selection == info.id { model.toggleProblem(info.id) } else { model.selection = info.id }
            }
    }

    private func row(_ info: NodeInfo, color: Color, detail: String?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(info.name).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            if info.isIncomplete {
                Image(systemName: "eye.slash").foregroundStyle(.secondary)
                    .accessibilityLabel("Partly unreadable")
                    .help(CollectRefusal.incomplete.errorDescription ?? "")
            }
            if let assessment = info.assessment, model.isComplete {
                if assessment.verdict == .keep {
                    Image(systemName: assessment.verdict.symbol).foregroundStyle(.secondary)
                        .accessibilityLabel(assessment.verdict.title)
                        .help("Keep. " + assessment.reason)
                } else {
                    VerdictBadge(verdict: assessment.verdict)
                }
            }
            Text(model.sizeText(info)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
    }

    private func open(_ id: NodeID) {
        if model.snapshot?.info(id)?.kind == .folder { model.enter(id) } else { model.askAbout(id) }
    }
}

/// What every row of an item does, whichever tab it is in.
private struct ItemRow: ViewModifier {
    let model: AppModel
    let id: NodeID

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 2)
            .listRowSeparator(.hidden)
            .contentShape(Rectangle())
            .listRowBackground(model.hovered == "\(id)" ? Color.white.opacity(0.08) : Color.clear)
            .onHover { inside in
                if inside { model.hovered = "\(id)" } else if model.hovered == "\(id)" { model.hovered = nil }
            }
            .itemProvider { model.dragProvider(for: id) }
            .tag(id)
    }
}

/// Volume space that is not in the tree, pinned under the list.
private struct SpaceFooter: View {
    let space: VolumeSpace

    var body: some View {
        VStack(spacing: 4) {
            Divider().overlay(Palette.separator)
            if space.hidden > 0 {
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
