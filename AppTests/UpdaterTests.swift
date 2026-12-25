import Foundation
import Testing
@testable import DiskLyzer

@MainActor private final class FakeUpdater: UpdaterDriving {
    var canCheckForUpdates = false
    var automaticallyChecksForUpdates = true
    var automaticallyDownloadsUpdates = true
    var lastUpdateCheckDate: Date?
    var onChange: (@MainActor () -> Void)?
    var checks = 0
    func checkForUpdates() { checks += 1 }
}

@MainActor private final class Flag {
    var busy = true
    var installs = 0
}

@Suite @MainActor struct UpdaterTests {
    @Test func aBusyAppPostponesTheRelaunchUntilItIsDone() async throws {
        let flag = Flag()
        let gate = RelaunchGate(isBusy: { flag.busy }, interval: .milliseconds(5))
        #expect(gate.postpone { flag.installs += 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(flag.installs == 0)
        flag.busy = false
        try await Task.sleep(for: .milliseconds(100))
        #expect(flag.installs == 1)
    }

    @Test func anIdleAppIsNotPostponed() {
        let gate = RelaunchGate(isBusy: { false })
        #expect(!gate.postpone {})
    }

    @Test func aRunningScanCountsAsBusy() {
        let model = AppModel()
        #expect(!model.isBusyForUpdate)
        model.showSampleScan(waiting: false)
        #expect(model.isBusyForUpdate)
    }

    @Test func settingsMapToTheUpdater() {
        let fake = FakeUpdater()
        let updates = Updates(driver: fake)
        #expect(updates.checksAutomatically && updates.installsAutomatically && !updates.canCheck)
        updates.setChecksAutomatically(false)
        updates.setInstallsAutomatically(false)
        #expect(!fake.automaticallyChecksForUpdates && !fake.automaticallyDownloadsUpdates)
        #expect(!updates.checksAutomatically && !updates.installsAutomatically)
        updates.checkNow()
        #expect(fake.checks == 1)
        fake.canCheckForUpdates = true
        fake.lastUpdateCheckDate = .now
        fake.onChange?()
        #expect(updates.canCheck && updates.lastChecked == fake.lastUpdateCheckDate)
    }

    @Test func theUpdaterStartsOnlyInAReleaseRunByAPerson() {
        #expect(Updates.isAllowed(debugBuild: false, arguments: ["app"], environment: [:]))
        #expect(!Updates.isAllowed(debugBuild: true, arguments: ["app"], environment: [:]))
        #expect(!Updates.isAllowed(debugBuild: false, arguments: ["app"],
                                   environment: ["XCTestConfigurationFilePath": "x"]))
        #expect(!Updates.isAllowed(debugBuild: false, arguments: ["app"],
                                   environment: ["XCODE_RUNNING_FOR_PREVIEWS": "1"]))
        for option in ["--shot", "--ui"] {
            #expect(!Updates.isAllowed(debugBuild: false, arguments: ["app", option, "x"], environment: [:]))
        }
        #expect(Updates.makeDriver(isBusy: { false }) is DormantUpdater)
        #expect(!Updates(driver: DormantUpdater()).canCheck)
    }

    @Test func theBundleDescribesTheFeed() {
        let info = Bundle.main.infoDictionary ?? [:]
        #expect(info["SUFeedURL"] as? String
                == "https://github.com/AA1labs/DiskLyzer/releases/latest/download/appcast.xml")
        #expect(info["SUPublicEDKey"] as? String == "0ZYkfuVbUW8eA+kx2klqw//pT2x88Ceu+CiymV3K32c=")
        #expect(info["SUEnableAutomaticChecks"] as? Bool == true)
        #expect(info["SUAutomaticallyUpdate"] as? Bool == true)
        #expect(info["SUScheduledCheckInterval"] as? Int == 86_400)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SUEnableSystemProfiling"] as? Bool == false)
        #expect(info["CFBundleShortVersionString"] as? String == "0.9.1")
        #expect(info["CFBundleVersion"] as? String == "2")
    }
}
