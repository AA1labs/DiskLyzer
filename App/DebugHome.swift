#if DEBUG
import Foundation

/// The start screen with its tools checked, over the made-up homes given with `--quick-home` and
/// `--sweep-home`, or asking for a scan.
@MainActor enum DebugHome {
    static func show(_ state: String, in model: AppModel) async {
        if state == "home-need-scan" { return model.showFiles(.largeFiles) }
        guard state == "home-statuses" else { return }
        await DebugFiles.show("quick-list", in: model)
        await DebugSweeps.show("inst-list", in: model)
        await DebugSweeps.show("left-list", in: model)
        model.showStart()
    }
}
#endif
