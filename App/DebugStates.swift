#if DEBUG
import AppKit

/// Puts the window into a given state so that it can be checked from a picture.
/// It never removes anything and never starts a CLI.
@MainActor enum DebugStates {
    static func apply(to model: AppModel) {
        guard let state = LaunchOptions.value("--ui") else { return announce(model) }
        Task {
            await model.scanTask?.value
            await model.layoutTask?.value
            show(state, in: model)
            announce(model)
        }
    }

    private static func show(_ state: String, in model: AppModel) {
        let flagged = model.map.problems.first
        switch state {
        case "bars": model.viewMode = .bars
        case "problems": model.tab = .problems
        case "ask":
            guard let flagged else { return }
            model.askAbout(flagged.id)
            model.ask.showSample(for: flagged.id)
        case "review", "confirm-permanent", "confirm-trash":
            for info in model.map.problems { model.collect(info.id) }
            for info in model.map.children where info.name == "media" { model.collect(info.id) }
            model.collector.openReview()
            if state == "confirm-permanent" { model.collector.request(.permanent) }
            if state == "confirm-trash" { model.collector.request(.trash) }
        default: break
        }
    }

    private static func announce(_ model: AppModel) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            let numbers = NSApp.windows.filter(\.isVisible).map { "\($0.windowNumber)" }.joined(separator: " ")
            FileHandle.standardError.write(Data("WINDOWS \(numbers)\n".utf8))
        }
    }
}
#endif
