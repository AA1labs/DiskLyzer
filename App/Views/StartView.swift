import DiskEngine
import SwiftUI

struct StartView: View {
    let model: AppModel
    @State private var hasFullAccess = true

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Disks and Folders").font(.system(size: 28, weight: .light))
                if let error = model.scanError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                rows
                HStack {
                    Button("Choose Folder...") {
                        if let url = SystemActions.chooseFolder() { model.scan(url) }
                    }
                    .keyboardShortcut("o")
                    .disabled(model.scanning != nil)
                    Spacer()
                }
                applications
                if !hasFullAccess { accessNotice }
            }
            .frame(maxWidth: 680)
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            model.refreshVolumes()
            hasFullAccess = SystemActions.hasFullDiskAccess
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.volumes) { volume in
                if let progress = model.scanning, model.scanRow == volume.url {
                    ScanRow(model: model, progress: progress, name: volume.name, symbol: "internaldrive")
                } else {
                    VolumeRow(volume: volume) { model.scan(volume.url) }
                        .disabled(model.scanning != nil)
                }
                Divider().overlay(Palette.separator)
            }
            if let progress = model.scanning, model.scanRow == nil {
                ScanRow(model: model, progress: progress,
                        name: DisplayText.escaped(progress.url.lastPathComponent), symbol: "folder")
                Divider().overlay(Palette.separator)
            }
        }
    }

    private var applications: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.separator)
            HStack(spacing: 14) {
                Image(systemName: "square.grid.2x2").font(.system(size: 26, weight: .light))
                    .frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Applications").font(.title3.weight(.light))
                    Text("Uninstall apps and their files").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open") { model.showApplications() }
                    .accessibilityLabel("Open Applications")
                    .disabled(model.scanning != nil)
            }
            .padding(.vertical, 12)
            Divider().overlay(Palette.separator)
        }
    }

    private var accessNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Full Disk Access is off", systemImage: "lock.shield")
            Text("Scanning still works, but some folders cannot be read, so their size shows as hidden space "
                 + "and they cannot be removed from the app.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Full Disk Access Settings") { SystemActions.openFullDiskAccessSettings() }
                .buttonStyle(.link)
        }
    }
}

private struct VolumeRow: View {
    let volume: VolumeInfo
    let scan: () -> Void

    private var usedShare: Double {
        Double(volume.total - min(volume.free, volume.total)) / Double(max(volume.total, 1))
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "internaldrive").font(.system(size: 30, weight: .light))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(volume.name).font(.title3.weight(.light))
                    Spacer()
                    Text("\(Format.bytes(volume.free)) free of \(Format.bytes(volume.total))")
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: usedShare)
                    .tint(usedShare > 0.9 ? .red : .accentColor)
                    .accessibilityLabel("Used space")
            }
            Button("Scan", action: scan)
                .accessibilityLabel("Scan \(volume.name)")
        }
        .padding(.vertical, 12)
    }
}
