#if DEBUG
import DiskEngine
import Foundation

/// The Applications screen over made-up apps in the folder given with `--apps-root`. Without it
/// nothing is read, so a picture never shows or moves anything real.
@MainActor enum DebugApps {
    static func show(_ state: String, in model: AppModel) async {
        guard let root = LaunchOptions.value("--apps-root") else { return }
        model.uninstall = services(root: root, running: state == "apps-running")
        // Every app then needs Finder, which the stand-in may not control.
        if state == "apps-permission" { chmod("\(root)/Applications", 0o555) }
        model.showApplications()
        await model.uninstall.ready()
        if state == "apps-loading" {
            return model.uninstall.showSampleReading(model.uninstall.apps.map(\.path))
        }
        if state == "apps-measuring" { return model.uninstall.showSampleMeasuring() }
        guard state != "apps" else { return }
        let names = state == "apps-admin" ? ["Sketch Board"] : ["Paper Plane", "Sketch Board"]
        for name in names {
            model.uninstall.toggle("\(root)/Applications/\(name).app")
        }
        await model.uninstall.ready()
        if state == "apps-moving" { model.uninstall.showSampleMoving() }
        if state == "apps-partly" { chmod("\(root)/Applications/Sketch Board.app", 0o000) }
        if ["apps-removed", "apps-partly", "apps-permission"].contains(state) {
            await model.uninstall.moveToTrash()
        }
        await model.uninstall.ready()
    }

    /// In place of Finder, which is never asked anything from here.
    private static let standIn = PrivilegedMover(
        trash: { _ in throw FinderError.notAllowed }, move: { _, _ in throw FinderError.notAllowed })

    private static func services(root: String, running: Bool) -> UninstallModel {
        let roots = AppRoots(applicationFolders: [root + "/Applications"], userLibrary: root + "/Home/Library",
                             systemLibrary: root + "/Library")
        let cleaner = Cleaner(trash: { url in
            guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = URL(fileURLWithPath: "\(root)/Trash/\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
        return UninstallModel(
            discovery: AppDiscovery(roots: roots), finder: RelatedFileFinder(roots: roots),
            uninstaller: Uninstaller(cleaner: cleaner, roots: roots, mover: standIn, trash: root + "/Trash"),
            running: {
                running ? [RunningProcess(bundleIdentifier: "com.example.paperplane", path: nil)] : []
            },
            quit: { _ in })
    }
}
#endif
