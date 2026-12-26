import DiskEngine
import SwiftUI

/// What can be done with a disk or a scanned folder. The button and the right-click menu share it.
struct DiskMenuItems: View {
    let model: AppModel
    let url: URL
    /// Nil for a scanned folder, which cannot be ejected.
    var volume: VolumeInfo?

    var body: some View {
        if model.canForget(url) {
            Button("Full Rescan") { model.scan(url, full: true) }
        }
        Button("Forget Last Scan") { model.forgetLastScan() }
            .disabled(!model.canForget(url))
        Button("Show in Finder") { SystemActions.reveal(url.path) }
        Button("Get Info") { SystemActions.getInfo(url) }
        if let volume, volume.traits.canEject {
            Divider()
            Button("Eject \"\(volume.name)\"") { Task { await model.eject(volume) } }
                .disabled(!model.canEject(volume))
                .help(DiskWording.ejectHelp(name: volume.name, others: model.sharing(volume)))
        }
    }
}

/// The small button that opens the same items.
struct DiskMenu: View {
    let model: AppModel
    let url: URL
    let name: String
    var volume: VolumeInfo?

    var body: some View {
        Menu {
            DiskMenuItems(model: model, url: url, volume: volume)
        } label: {
            Image(systemName: "ellipsis").frame(height: 16)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.app)
        .fixedSize()
        .help(help)
        .accessibilityLabel("Options for \(name)")
    }

    private var help: String {
        let others = volume.map(model.sharing) ?? []
        guard let volume, volume.traits.canEject, !others.isEmpty else { return "Options" }
        return "Eject: \(DiskWording.ejectHelp(name: volume.name, others: others).lowercasedFirst)"
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
