import DiskEngine
import SwiftUI

struct BrowserView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(model: model)
            Divider().overlay(Palette.separator)
            if let progress = model.scanning { ScanStatusLine(model: model, progress: progress) }
            columns
        }
        .ignoresSafeArea(edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.checkTrash()
        }
    }

    private var columns: some View {
        GeometryReader { window in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    notices
                    if model.viewMode.isFileList {
                        fileList.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        map
                        MapLegend()
                    }
                    TrashBar(model: model)
                    CollectorBar(model: model)
                }
                .frame(minWidth: ChatPane.mapMinimumWidth, maxWidth: .infinity)
                if !model.viewMode.isFileList {
                    Divider().overlay(Palette.separator)
                    ItemListView(model: model)
                        .frame(width: ChatPane.listWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                if model.chat.isOpen {
                    ChatResizeHandle(chat: model.chat, total: window.size.width)
                    ChatSidebar(model: model)
                        .frame(width: model.chat.width(fitting: window.size.width))
                }
            }
        }
    }

    @ViewBuilder private var fileList: some View {
        if !model.isComplete {
            Text(AppModel.unavailableReason).foregroundStyle(Palette.secondary)
        } else if model.viewMode == .largeFiles {
            LargeFilesView(model: model)
        } else {
            DuplicatesView(model: model)
        }
    }

    @ViewBuilder private var map: some View {
        if model.viewMode == .sunburst {
            SunburstView(model: model)
        } else {
            BarsView(model: model)
        }
    }

    @ViewBuilder private var notices: some View {
        if model.collector.hasPartialFailure {
            HStack {
                Label("A delete stopped partway, so sizes are out of date.", systemImage: "exclamationmark.triangle")
                Button("Rescan") { model.rescan() }
            }
            .foregroundStyle(.orange)
            .padding(.top, 8)
        }
        if model.isOldRememberedScan {
            HStack {
                // The age keeps up while the screen stays open.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Scanned \(Format.age(model.scannedAt)). Items that have changed since cannot be removed.")
                        .foregroundStyle(Palette.secondary)
                }
                Button("Rescan") { model.rescan() }
                    .buttonStyle(LinkStyle())
            }
            .font(.callout)
            .padding(.top, 8)
        }
        if let count = model.snapshot?.unreadableCount, count > 0 {
            HStack {
                Text("\(Format.count(count, "folder")) could not be read.").foregroundStyle(Palette.secondary)
                Button("Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
                    .buttonStyle(LinkStyle())
            }
            .font(.callout)
            .padding(.top, 8)
        }
    }
}

private struct TopBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(model.navigation.backStack.isEmpty)
                .accessibilityLabel("Back")
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(model.navigation.forwardStack.isEmpty)
                .accessibilityLabel("Forward")
            breadcrumb
            Spacer(minLength: 8)
            Picker("View", selection: $model.viewMode) {
                ForEach(AppModel.ViewMode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button("Rescan") { model.rescan() }
                .availableWhenComplete(model)
            chatToggle
        }
        .padding(.leading, 84)
        .padding(.trailing, 12)
        .frame(height: 38)
    }

    private var chatToggle: some View {
        let title = model.chat.isOpen ? "Hide Chat" : "Show Chat"
        return Button { model.chat.isOpen.toggle() } label: { Image(systemName: "bubble.right") }
            .accessibilityLabel(title)
            .help(title)
    }

    private var breadcrumb: some View {
        let trail = model.breadcrumb
        return BreadcrumbBar(steps: model.pathTitles.enumerated().map { index, title in
            BreadcrumbBar.Step(id: index, title: title) {
                if index == 0 { model.showStart() } else { model.enter(trail[index - 1].id) }
            }
        })
    }
}
