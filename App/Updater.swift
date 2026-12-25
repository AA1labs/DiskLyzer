import Foundation
import Observation
import Sparkle

/// What the app needs from an updater, so that tests and development builds can do without Sparkle.
@MainActor protocol UpdaterDriving: AnyObject {
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    var automaticallyDownloadsUpdates: Bool { get set }
    var lastUpdateCheckDate: Date? { get }
    /// Called when any of the values above may have changed.
    var onChange: (@MainActor () -> Void)? { get set }
    func checkForUpdates()
}

/// The updater as the menu and Settings show it.
@Observable @MainActor final class Updates {
    private(set) var canCheck = false
    private(set) var checksAutomatically = false
    private(set) var installsAutomatically = false
    private(set) var lastChecked: Date?
    private let driver: any UpdaterDriving

    init(driver: any UpdaterDriving) {
        self.driver = driver
        driver.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func refresh() {
        canCheck = driver.canCheckForUpdates
        checksAutomatically = driver.automaticallyChecksForUpdates
        installsAutomatically = driver.automaticallyDownloadsUpdates
        lastChecked = driver.lastUpdateCheckDate
    }

    // Written only when the user changes a setting, or Sparkle would take it for their choice.

    func setChecksAutomatically(_ on: Bool) {
        driver.automaticallyChecksForUpdates = on
        refresh()
    }

    func setInstallsAutomatically(_ on: Bool) {
        driver.automaticallyDownloadsUpdates = on
        refresh()
    }

    func checkNow() {
        driver.checkForUpdates()
        refresh()
    }

    /// Only a release build that a person opened may look for updates: no network and no prompts otherwise.
    static func isAllowed(debugBuild: Bool = isDebugBuild, arguments: [String] = CommandLine.arguments,
                          environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        !debugBuild && !LaunchOptions.isTestHost(environment) && !LaunchOptions.isAutomated(arguments)
            && environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
    }

    static func makeDriver(isBusy: @escaping @MainActor () -> Bool) -> any UpdaterDriving {
        isAllowed() ? SparkleUpdater(isBusy: isBusy) : DormantUpdater()
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}

/// Keeps the switches and does nothing else.
@MainActor final class DormantUpdater: UpdaterDriving {
    let canCheckForUpdates = false
    var automaticallyChecksForUpdates = true
    var automaticallyDownloadsUpdates = true
    let lastUpdateCheckDate: Date? = nil
    var onChange: (@MainActor () -> Void)?
    func checkForUpdates() {}
}

/// Holds back the relaunch for an update while work is under way.
@MainActor final class RelaunchGate {
    private let isBusy: @MainActor () -> Bool
    private let interval: Duration
    private var waiting: Task<Void, Never>?

    init(isBusy: @escaping @MainActor () -> Bool, interval: Duration = .milliseconds(500)) {
        self.isBusy = isBusy
        self.interval = interval
    }

    /// True if `install` was kept, to be called once the app is idle.
    func postpone(_ install: @escaping () -> Void) -> Bool {
        guard isBusy() else { return false }
        waiting?.cancel()
        waiting = Task { [isBusy, interval] in
            while isBusy() {
                do { try await Task.sleep(for: interval) } catch { return }
            }
            install()
        }
        return true
    }
}

/// Sparkle's standard updater and window. Creating it starts the scheduled checks.
@MainActor final class SparkleUpdater: NSObject, UpdaterDriving, SPUUpdaterDelegate {
    var onChange: (@MainActor () -> Void)?
    private let gate: RelaunchGate
    private var controller: SPUStandardUpdaterController!
    private var observations: [NSKeyValueObservation] = []

    init(isBusy: @escaping @MainActor () -> Bool) {
        gate = RelaunchGate(isBusy: isBusy)
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self,
                                                  userDriverDelegate: nil)
        observations = [
            controller.updater.observe(\.canCheckForUpdates) { [weak self] _, _ in self?.changed() },
            controller.updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in self?.changed() },
            controller.updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in self?.changed() }
        ]
    }

    /// Sparkle changes these on the main thread.
    private nonisolated func changed() {
        Task { @MainActor in onChange?() }
    }

    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }

    var lastUpdateCheckDate: Date? { controller.updater.lastUpdateCheckDate }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        gate.postpone(installHandler)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        onChange?()
    }
}
