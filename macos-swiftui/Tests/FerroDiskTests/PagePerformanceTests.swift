import XCTest
@testable import FerroDisk

@MainActor
final class PagePerformanceTests: XCTestCase {
    func testOnlyKnownPageNamesReachMarkers() async {
        var events: [PagePerformance.Event] = []
        let trace = PagePerformance { events.append($0) }
        trace.request("sentinel_playbooks")
        trace.appear("sentinel_playbooks")
        trace.request("/Users/example/private")
        trace.appear("internal-id")
        XCTAssertEqual(events, [.requested(.playbooks), .appeared(.playbooks), .requested(.other), .appeared(.other)])
    }

    func testSentinelFollowsSiblingPagesAndInactiveScansHaveNoPhases() async {
        var events: [PagePerformance.Event] = []
        let trace = PagePerformance { events.append($0) }
        trace.start(.sentinel)
        trace.selectionChanged("sentinel_activity")
        trace.complete(.sentinel, selected: "sentinel_activity")
        trace.start(.largeFiles)
        trace.phase(.largeFiles, .walk)
        trace.end(.largeFiles, .cancelled)
        trace.phase(.largeFiles, .walk)
        XCTAssertEqual(events, [
            .started(.sentinel), .selectionChanged(.events), .ended(.sentinel, .selected),
            .started(.largeFiles), .phase(.largeFiles, .walk), .ended(.largeFiles, .cancelled)
        ])
    }

    func testParallelScansCloseExactlyOnceIncludingReplacementAndShutdown() async {
        var events: [PagePerformance.Event] = []
        let trace = PagePerformance { events.append($0) }
        trace.start(.largeFiles)
        trace.start(.duplicates)
        trace.start(.duplicates)
        trace.complete(.largeFiles, selected: "files_duplicates")
        trace.complete(.duplicates, selected: "files_duplicates")
        trace.end(.duplicates, .cancelled)
        trace.start(.health)
        trace.cancelAll()
        trace.cancelAll()
        XCTAssertEqual(events, [
            .started(.largeFiles), .started(.duplicates), .ended(.duplicates, .replaced), .started(.duplicates),
            .ended(.largeFiles, .inactive), .ended(.duplicates, .selected), .started(.health), .ended(.health, .cancelled)
        ])
    }
}
