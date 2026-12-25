import DiskEngine
import SwiftUI

struct StartView: View {
    let model: AppModel
    @State private var hasFullAccess = true

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text(AppModel.homeTitle).font(.system(size: 28, weight: .light))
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
                tools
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
                    LiveFolderList(model: model)
                } else {
                    VolumeRow(model: model, volume: volume)
                        .disabled(model.scanning != nil)
                }
                Divider().overlay(Palette.separator)
            }
            if let progress = model.scanning, model.scanRow == nil {
                ScanRow(model: model, progress: progress,
                        name: DisplayText.escaped(progress.url.lastPathComponent), symbol: "folder")
                LiveFolderList(model: model)
                Divider().overlay(Palette.separator)
            }
            if let folder = model.finishedScan, model.finishedRow == nil {
                FolderRow(model: model, url: folder)
                Divider().overlay(Palette.separator)
            }
        }
    }

    /// The tools that need no scan, two to a row.
    private var tools: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.separator)
            HStack(spacing: 24) {
                ToolCell(symbol: "square.grid.2x2", title: "Applications",
                         text: "Uninstall apps and their files") { model.showApplications() }
                ToolCell(symbol: "sparkles", title: "Quick Clean", text: "Free space fast",
                         warning: model.isLowOnSpace ? "This disk is almost full" : nil) { model.showQuickClean() }
            }
            Divider().overlay(Palette.separator)
            HStack(spacing: 24) {
                ToolCell(symbol: "shippingbox", title: "Leftovers",
                         text: "Files of apps that are gone") { model.showSweep(.leftovers) }
                ToolCell(symbol: "arrow.down.circle", title: "Old Installers",
                         text: "Disk images and packages") { model.showSweep(.installers) }
            }
            Divider().overlay(Palette.separator)
        }
        .disabled(model.scanning != nil)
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

private struct ToolCell: View {
    let symbol: String
    let title: String
    let text: String
    var warning: String?
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 24, weight: .light))
                .frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.light))
                Text(text).font(.callout).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let warning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Palette.checkFirst)
                }
            }
            Spacer(minLength: 4)
            Button("Open", action: open)
                .buttonStyle(AppButtonStyle(isProminent: warning != nil))
                .accessibilityLabel("Open \(title)")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }
}

private struct VolumeRow: View {
    let model: AppModel
    let volume: VolumeInfo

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
                        .foregroundStyle(Palette.secondary)
                }
                ProgressView(value: usedShare)
                    .tint(usedShare > 0.9 ? .red : Palette.secondary)
                    .accessibilityLabel("Used space")
                if isScanned { ScanAge(model: model) }
            }
            if isScanned {
                FinishedScanButtons(model: model, url: volume.url, name: volume.name)
            } else {
                Button("Scan") { model.scan(volume.url) }
                    .buttonStyle(.appProminent)
                    .accessibilityLabel("Scan \(volume.name)")
            }
        }
        .padding(.vertical, 12)
    }

    private var isScanned: Bool { model.finishedRow == volume.url }
}

/// A scanned folder, which has no disk row of its own.
private struct FolderRow: View {
    let model: AppModel
    let url: URL

    var body: some View {
        let name = DisplayText.escaped(url.lastPathComponent)
        HStack(spacing: 14) {
            Image(systemName: "folder").font(.system(size: 30, weight: .light)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(name).font(.title3.weight(.light)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.bytes(model.snapshot?.info(0)?.bytes ?? 0)).foregroundStyle(Palette.secondary)
                }
                ScanAge(model: model)
            }
            FinishedScanButtons(model: model, url: url, name: name)
        }
        .padding(.vertical, 12)
    }
}

private struct ScanAge: View {
    let model: AppModel

    var body: some View {
        // The age keeps up while the screen stays open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            Text("Scanned \(Format.age(model.scannedAt))").font(.caption).foregroundStyle(Palette.secondary)
        }
    }
}

private struct FinishedScanButtons: View {
    let model: AppModel
    let url: URL
    let name: String

    var body: some View {
        HStack(spacing: 8) {
            Button("Rescan") { model.scan(url) }
                .accessibilityLabel("Rescan \(name)")
            Button("Open") { model.showResults() }
                .buttonStyle(.appProminent)
                .accessibilityLabel("Open the finished scan of \(name)")
        }
    }
}
