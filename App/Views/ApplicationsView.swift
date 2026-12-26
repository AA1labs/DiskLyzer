import DiskEngine
import SwiftUI

struct ApplicationsView: View {
    let model: AppModel

    private var uninstall: UninstallModel { model.uninstall }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(Palette.separator)
            AnalysingSwap(isBusy: isReading, busy: AnalysingView(now: uninstall.reading)) {
                panes.analysingCover(uninstall.moving?.analysing, delay: .zero, atLeast: .seconds(1))
            }
        }
        .ignoresSafeArea(edges: .top)
        // Background apps send no notification when they start or quit, so this looks again.
        .task {
            while !Task.isCancelled {
                uninstall.refreshRunning()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The first reading, before there is anything to list.
    private var isReading: Bool { uninstall.isLoading && uninstall.apps.isEmpty }

    private var panes: some View {
        HStack(spacing: 0) {
            AppListPane(model: uninstall).frame(width: 340)
            Divider().overlay(Palette.separator)
            VStack(spacing: 0) {
                notice
                AppDetailPane(app: model, model: uninstall)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                UninstallFooter(model: uninstall)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { model.showStart() } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Back")
                .disabled(uninstall.isRemoving)
            BreadcrumbBar(steps: [
                .init(id: 0, title: AppModel.homeTitle) { model.showStart() },
                .init(id: 1, title: "Applications") {}
            ])
            .disabled(uninstall.isRemoving)
        }
        .padding(.leading, 84)
        .padding(.trailing, 12)
        .frame(height: 38)
    }

    @ViewBuilder private var notice: some View {
        if uninstall.unreadable {
            HStack {
                Text("Some folders could not be read. Allow Full Disk Access to see everything.")
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
                Button("Settings") { SystemActions.openFullDiskAccessSettings() }
                    .buttonStyle(LinkStyle())
                    .accessibilityLabel("Open Full Disk Access Settings")
                Spacer(minLength: 0)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
    }
}
