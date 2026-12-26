import SwiftUI

/// The disks first, then the tools.
struct StartView: View {
    let model: AppModel
    @State private var hasFullAccess = true

    private static let margin: CGFloat = 40

    var body: some View {
        Group {
            if let progress = model.scanning {
                ScanningView(model: model, progress: progress)
            } else {
                idle
            }
        }
        .onAppear {
            model.refreshVolumes()
            hasFullAccess = SystemActions.hasFullDiskAccess
        }
        .onReceive(SystemActions.volumeChanges) { model.refreshVolumes() }
        .confirmationDialog("Scan first", isPresented: isAskingForScan, titleVisibility: .visible,
                            presenting: model.scanNeededFor) { mode in
            scanChoices(mode)
        } message: { mode in
            Text("\(mode.rawValue) needs a finished scan.")
        }
        .alert("Could not eject \"\(model.disks.failure?.name ?? "")\"", isPresented: hasEjectFailed,
               presenting: model.disks.failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
    }

    private var idle: some View {
        GeometryReader { space in
            let width = max(min(space.size.width - 2 * Self.margin, 960), 0)
            PageScroll {
                page(width: width)
                    .frame(width: width, alignment: .leading)
                    .padding(.top, 40)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var hasEjectFailed: Binding<Bool> {
        Binding(get: { model.disks.failure != nil }, set: { if !$0 { model.disks.failure = nil } })
    }

    private func page(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                if let error = model.scanError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                DiskArea(model: model)
            }
            ToolGrid(model: model, width: width)
            if !hasFullAccess { accessNotice }
        }
    }

    private var isAskingForScan: Binding<Bool> {
        Binding(get: { model.scanNeededFor != nil }, set: { if !$0 { model.scanNeededFor = nil } })
    }

    @ViewBuilder private func scanChoices(_ mode: AppModel.ViewMode) -> some View {
        if let disk = model.startupDisk {
            Button("Scan \(disk.name)") { model.scan(disk.url, thenShow: mode) }
        }
        Button("Choose Folder...") {
            if let url = SystemActions.chooseFolder() { model.scan(url, thenShow: mode) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private var accessNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Full Disk Access is off", systemImage: "lock.shield")
            Text("Scanning still works, but some folders cannot be read, so their size shows as hidden space "
                 + "and they cannot be removed from the app.")
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
                .buttonStyle(LinkStyle())
        }
    }
}
