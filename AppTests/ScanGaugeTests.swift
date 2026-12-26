import Testing
@testable import DiskLyzer

@Suite struct ScanGaugeTests {
    private func volume(_ found: UInt64, from gauge: ScanGauge = .empty) -> ScanGauge {
        gauge.taking(found: found, used: 1000)
    }

    @Test func aVolumeScanCountsFoundAgainstUsedSpace() {
        #expect(volume(360).share == 0.36 && volume(360).percent == 36)
        #expect(volume(290).percent == 29)
    }

    @Test func itStopsShortOfDoneWhileRunning() {
        #expect(volume(5000).share == 0.99 && volume(5000).percent == 99)
    }

    @Test func itNeverGoesBack() {
        #expect(volume(100, from: volume(500)).share == 0.5)
    }

    @Test func thereIsNoShareWithoutUsedSpace() {
        #expect(ScanGauge.used(total: 100, free: 40) == 60)
        #expect(ScanGauge.used(total: 0, free: 0) == nil)
        #expect(ScanGauge.used(total: 100, free: 100) == nil)
        #expect(ScanGauge.used(total: 10, free: 100) == nil)
        for used in [nil, 0] as [UInt64?] {
            let gauge = ScanGauge.empty.taking(found: 9, used: used)
            #expect(gauge.share == nil && gauge.percent == nil)
        }
    }
}
