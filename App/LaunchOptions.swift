import AppKit

/// Launch arguments used for testing: `--scan <path>`, and in debug builds `--ui` and `--shot`.
enum LaunchOptions {
    static func value(_ name: String, in arguments: [String] = CommandLine.arguments) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Whether the app was launched only to run the tests in it.
    static func isTestHost(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment.keys.contains { $0.hasPrefix("XCTest") || $0.hasPrefix("XCInject") }
    }

    /// A run driven by launch options, which reads nothing but what it was given.
    static func isAutomated(_ arguments: [String] = CommandLine.arguments) -> Bool {
        #if DEBUG
        return ["--shot", "--ui", "--scan"].contains(where: arguments.contains)
        #else
        return false
        #endif
    }

    /// Where the last scan is kept. Nil for tests, previews and debug runs, which must not touch
    /// the real file. Debug builds take `--store <folder>` for made-up data.
    static func store(arguments: [String] = CommandLine.arguments,
                      environment: [String: String] = ProcessInfo.processInfo.environment) -> ScanStore? {
        if isTestHost(environment) || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" { return nil }
        #if DEBUG
        if let folder = value("--store", in: arguments) {
            return ScanStore(folder: URL(fileURLWithPath: folder, isDirectory: true))
        }
        if isAutomated(arguments) { return nil }
        #endif
        return .standard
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
