import Foundation
import Testing
@testable import DiskLyzer

@Suite struct TestHostTests {
    @Test @MainActor func theHostReadsNothingReal() throws {
        let real = String(cString: getpwuid(getuid()).pointee.pw_dir)
        #expect(NSHomeDirectory() != real && !NSHomeDirectory().hasPrefix(real + "/"))
        #expect(LaunchOptions.isTestHost())
        #expect(LaunchOptions.store() == nil)
        // Answered without opening anything.
        #expect(SystemActions.hasFullDiskAccess)
    }

    @Test func launchOptionRunsAreAutomated() {
        for option in ["--shot", "--ui", "--scan"] {
            #expect(LaunchOptions.isAutomated(["app", option, "x"]))
        }
        #expect(!LaunchOptions.isAutomated(["app"]) && !LaunchOptions.isTestHost([:]))
    }
}
