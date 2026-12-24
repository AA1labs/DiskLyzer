import AppKit

/// Launch arguments used for testing: `--scan <path>`, and in debug builds `--ui` and `--shot`.
enum LaunchOptions {
    static func value(_ name: String, in arguments: [String] = CommandLine.arguments) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    @MainActor private static var applied = false

    @MainActor static func apply(to model: AppModel) {
        guard !applied else { return }
        applied = true
        NSApp.appearance = NSAppearance(named: .darkAqua)
        if let path = value("--scan") {
            model.scan(URL(fileURLWithPath: path, isDirectory: true))
        }
        #if DEBUG
        DebugStates.apply(to: model)
        #endif
    }
}
