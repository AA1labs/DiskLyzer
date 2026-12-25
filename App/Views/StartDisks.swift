import DiskEngine
import SwiftUI

/// The startup disk large, then one quiet line for each other disk and for a scanned folder.
/// A running scan takes their place.
struct DiskArea: View {
    let model: AppModel

    var body: some View {
        if let progress = model.scanning {
            ScanBlock(model: model, progress: progress, name: name(of: progress))
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if let disk = model.startupDisk { StartupDisk(model: model, disk: disk) }
                others
            }
        }
    }

    @ViewBuilder private var others: some View {
        let volumes = model.volumes.filter { $0.url != model.startupDisk?.url }
        let folder = model.finishedRow == nil ? model.finishedScan : nil
        if !volumes.isEmpty || folder != nil {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(volumes) { VolumeLine(model: model, volume: $0) }
                if let folder { FolderLine(model: model, url: folder) }
            }
        }
    }

    private func name(of progress: AppModel.ScanProgress) -> String {
        model.volumes.first { $0.url == model.scanRow }?.name
            ?? DisplayText.escaped(progress.url.lastPathComponent)
    }
}

private struct StartupDisk: View {
    let model: AppModel
    let disk: VolumeInfo

    private var isScanned: Bool { model.finishedRow == disk.url }

    var body: some View {
        DiskBlock(name: disk.name, figure: "\(Format.bytes(disk.free)) free",
                  note: "of \(Format.bytes(disk.total))") {
            UsedBar(share: disk.usedShare)
        } caption: {
            if isScanned { ScanAge(model: model) } else { Text(" ").accessibilityHidden(true) }
        } buttons: {
            buttons
        }
    }

    @ViewBuilder private var buttons: some View {
        if isScanned {
            Button("Open") { model.showResults() }
                .buttonStyle(.appProminent)
                .accessibilityLabel("Open the finished scan of \(disk.name)")
            Button("Rescan") { model.scan(disk.url) }
                .accessibilityLabel("Rescan \(disk.name)")
        } else {
            // Bright only while no other button on the screen is.
            Button("Scan disk") { model.scan(disk.url) }
                .buttonStyle(AppButtonStyle(isProminent: model.finishedScan == nil))
                .accessibilityLabel("Scan \(disk.name)")
        }
        Button("Choose Folder...") {
            if let url = SystemActions.chooseFolder() { model.scan(url) }
        }
        .buttonStyle(LinkStyle())
        .keyboardShortcut("o")
    }
}

private struct VolumeLine: View {
    let model: AppModel
    let volume: VolumeInfo

    var body: some View {
        QuietLine(symbol: "internaldrive", name: volume.name, detail: volume.freeText,
                  isFull: volume.usedShare > 0.9) {
            if model.finishedRow == volume.url {
                ScanAge(model: model).font(.caption).foregroundStyle(Palette.secondary)
                FinishedScanButtons(model: model, url: volume.url, name: volume.name)
            } else {
                Button("Scan") { model.scan(volume.url) }
                    .accessibilityLabel("Scan \(volume.name)")
            }
        }
    }
}

/// A scanned folder, which is no disk.
private struct FolderLine: View {
    let model: AppModel
    let url: URL

    var body: some View {
        let name = DisplayText.escaped(url.lastPathComponent)
        QuietLine(symbol: "folder", name: name, detail: Format.bytes(model.snapshot?.info(0)?.bytes ?? 0)) {
            ScanAge(model: model).font(.caption).foregroundStyle(Palette.secondary)
            FinishedScanButtons(model: model, url: url, name: name)
        }
    }
}

private struct QuietLine<Trailing: View>: View {
    let symbol: String
    let name: String
    let detail: String
    var isFull = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Palette.secondary).accessibilityHidden(true)
            Text(name).lineLimit(1).truncationMode(.middle)
            Text(detail).foregroundStyle(isFull ? .red : Palette.secondary).fixedSize()
            Spacer(minLength: 12)
            trailing
        }
    }
}

private struct ScanAge: View {
    let model: AppModel

    var body: some View {
        // The age keeps up while the screen stays open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            Text("Scanned \(Format.age(model.scannedAt))")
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

extension VolumeInfo {
    var freeText: String { "\(Format.bytes(free)) free of \(Format.bytes(total))" }
    var usedShare: Double { Double(total - min(free, total)) / Double(max(total, 1)) }
}
