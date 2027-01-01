import FerroDiskSentinel
import XCTest

final class SentinelIndexWatchdogTests: XCTestCase {
    func testSustainedBackgroundCPUTriggersBackoffAndChecksRecovery() {
        var guardrail = SentinelIndexWatchdog()
        for _ in 0..<4 {
            XCTAssertEqual(guardrail.observe(cpuPercent: 250, backgroundIndexActive: false), .observe)
        }
        XCTAssertEqual(guardrail.observe(cpuPercent: 90, backgroundIndexActive: true), .observe)
        XCTAssertEqual(guardrail.observe(cpuPercent: 5, backgroundIndexActive: true), .observe)
        for _ in 0..<2 {
            XCTAssertEqual(guardrail.observe(cpuPercent: 85, backgroundIndexActive: true), .observe)
        }
        XCTAssertEqual(guardrail.observe(cpuPercent: 85, backgroundIndexActive: true), .backOff)
        XCTAssertEqual(guardrail.observe(cpuPercent: 80, backgroundIndexActive: true), .observe)
        XCTAssertEqual(guardrail.observe(cpuPercent: 5, backgroundIndexActive: false), .observe)
        XCTAssertEqual(guardrail.observe(cpuPercent: 5, backgroundIndexActive: false), .recovered)
        XCTAssertEqual(guardrail.observe(cpuPercent: 5, backgroundIndexActive: false), .observe)
    }
}
