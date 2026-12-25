import DiskEngine
import SwiftUI

/// The startup disk large, then a small block for each other disk and for a scanned folder.
/// A running scan takes their place.
struct DiskArea: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let progress = model.scanning {
                ScanBlock(model: model, progress: progress, name: name(of: progress), detail: detail)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if let disk = model.startupDisk { StartupDisk(model: model, disk: disk) }
                    others
                }
            }
        }
        .alert("Could not eject \"\(model.disks.failure?.name ?? "")\"", isPresented: hasFailed,
               presenting: model.disks.failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
    }

    private var hasFailed: Binding<Bool> {
        Binding(get: { model.disks.failure != nil }, set: { if !$0 { model.disks.failure = nil } })
    }

    @ViewBuilder private var others: some View {
        let volumes = model.volumes.filter { $0.url != model.startupDisk?.url }
        // A disk that has already left does not come back as a folder.
        let folder = model.finishedRow == nil ? model.finishedScan.flatMap { model.disks.hasDeparted($0) ? nil : $0 }
            : nil
        if !volumes.isEmpty || folder != nil {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(volumes) { VolumeLine(model: model, volume: $0) }
                if let folder { FolderLine(model: model, url: folder) }
            }
            .animation(reduceMotion ? nil : .default, value: volumes.map(\.url))
        }
    }

    private var scannedDisk: VolumeInfo? { model.volumes.first { $0.url == model.scanRow } }

    private var detail: String {
        scannedDisk.map { DiskWording.description(total: $0.total, traits: $0.traits) } ?? " "
    }

    private func name(of progress: AppModel.ScanProgress) -> String {
        scannedDisk?.name ?? DisplayText.escaped(progress.url.lastPathComponent)
    }
}

private struct StartupDisk: View {
    let model: AppModel
    let disk: VolumeInfo

    private var isScanned: Bool { model.finishedRow == disk.url }

    var body: some View {
        DiskBlock(name: disk.name, detail: DiskWording.description(total: disk.total, traits: disk.traits),
                  figure: Format.bytes(disk.free), note: "free") {
            UsedBar(share: disk.usedShare, isLow: disk.isLow)
        } caption: {
            if isScanned { ScanAge(model: model) } else { Text(" ").accessibilityHidden(true) }
        } buttons: {
            buttons
        }
        .contentShape(Rectangle())
        .contextMenu { DiskMenuItems(model: model, url: disk.url, volume: disk) }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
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
            DiskMenu(model: model, url: disk.url, name: disk.name, volume: disk)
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
        if model.disks.isLeaving(volume.url) {
            EjectingLine(symbol: "internaldrive", name: volume.name)
        } else {
            line
        }
    }

    private var line: some View {
        QuietLine(symbol: "internaldrive", name: volume.name) {
            Text("\(DiskWording.description(total: volume.total, traits: volume.traits)) \u{00B7} ")
                + Text("\(Format.bytes(volume.free)) free")
                    .foregroundStyle(volume.isLow ? Palette.checkFirst : Palette.secondary)
        } bar: {
            UsedBar(share: volume.usedShare, isLow: volume.isLow).frame(width: 220, height: 5)
        } trailing: {
            if model.finishedRow == volume.url {
                ScanAge(model: model).font(.caption).foregroundStyle(Palette.secondary)
                FinishedScanButtons(model: model, url: volume.url, name: volume.name)
            } else {
                Button("Scan") { model.scan(volume.url) }
                    .disabled(model.disks.ejecting != nil)
                    .accessibilityLabel("Scan \(volume.name)")
            }
            DiskMenu(model: model, url: volume.url, name: volume.name, volume: volume)
        }
        .contextMenu { DiskMenuItems(model: model, url: volume.url, volume: volume) }
    }
}

/// A scanned folder, which is no disk.
private struct FolderLine: View {
    let model: AppModel
    let url: URL

    var body: some View {
        if model.disks.isLeaving(url) {
            EjectingLine(symbol: "folder", name: name)
        } else {
            line
        }
    }

    private var name: String { DisplayText.escaped(url.lastPathComponent) }

    private var line: some View {
        QuietLine(symbol: "folder", name: name) {
            Text("\(Format.bytes(model.snapshot?.info(0)?.bytes ?? 0)) folder")
        } bar: {
            EmptyView()
        } trailing: {
            ScanAge(model: model).font(.caption).foregroundStyle(Palette.secondary)
            FinishedScanButtons(model: model, url: url, name: name)
            DiskMenu(model: model, url: url, name: name)
        }
        .contextMenu { DiskMenuItems(model: model, url: url) }
    }
}

/// A row whose disk is on its way out, with nothing left to press.
private struct EjectingLine: View {
    let symbol: String
    let name: String

    var body: some View {
        QuietLine(symbol: symbol, name: name) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).accessibilityHidden(true)
                Text("Ejecting...")
            }
        } bar: {
            EmptyView()
        } trailing: {
            EmptyView()
        }
        .opacity(0.6)
        .accessibilityElement(children: .combine)
    }
}

/// An icon, a name over what it is and its bar, and the buttons.
private struct QuietLine<Detail: View, Bar: View, Trailing: View>: View {
    let symbol: String
    let name: String
    @ViewBuilder let detail: Detail
    @ViewBuilder let bar: Bar
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Palette.secondary).frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(Palette.secondary).monospacedDigit().lineLimit(1)
                bar
            }
            Spacer(minLength: 12)
            trailing
        }
        .contentShape(Rectangle())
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
    var usedShare: Double { Double(total - min(free, total)) / Double(max(total, 1)) }
    @MainActor var isLow: Bool { AppModel.isLowOnSpace(free: free, total: total) }
}
