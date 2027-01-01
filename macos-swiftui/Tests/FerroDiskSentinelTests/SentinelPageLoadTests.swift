import FerroDiskScanner
import Foundation
import XCTest
@testable import FerroDiskSentinel

@MainActor
final class SentinelPageLoadTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testLogTailSurvivesCorruptPrefixAndPartialLastWrite() throws {
        let url = directory.appendingPathComponent("events.jsonl")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var log = Data(repeating: 0xff, count: 3 * 1024 * 1024)
        for i in 0..<250 {
            log.append(10)
            let event = SentinelEventRecord(
                id: String(i), timestamp: Date(timeIntervalSince1970: Double(i)),
                kind: "dry_run", profileId: "a", path: "/fixture", bytes: 0,
                stage: .budgetReceipt, detail: String(repeating: "é", count: 500)
            )
            log.append(try encoder.encode(event))
        }
        log.append(Data("\n{partial".utf8))
        try log.write(to: url)
        XCTAssertEqual(SentinelEventLogStore.readRecentEvents(from: url).map(\.id), (50..<250).reversed().map(String.init))
        XCTAssertTrue(SentinelEventLogStore.readRecentEvents(from: url, limit: 0).isEmpty)
    }

    func testPlaybooksReappearanceJoinsMeasurementAndReusesEmptyResult() async throws {
        let probe = MeasurementProbe()
        let session = SentinelPlaybookSession(store: .init(homeDirectory: directory.path)) { _ in
            await probe.record()
            return []
        }
        for _ in 0..<10 { session.measureIfNeeded() }
        for _ in 0..<200 where session.isMeasuring { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(session.isMeasuring)
        session.measureIfNeeded()
        XCTAssertFalse(session.isMeasuring)
        let starts = await probe.starts
        XCTAssertEqual(starts, 1)
    }

    func testCancelledWorktreeReadDoesNotLaunchTheFolderSweep() async throws {
        let root = directory.path
        try FileManager.default.createDirectory(atPath: root + "/fixture/subfolder", withIntermediateDirectories: true)
        let task = Task { @MainActor in
            WorktreeFactCollector(homeDirectory: root).collect(roots: [root]) { _ in nil }
        }
        task.cancel()
        let result = await task.value
        XCTAssertTrue(result.isEmpty)
    }

    func testMissingVsCorruptData() async throws {
        let config = directory.appendingPathComponent("config.json")
        let store = SentinelProfileStore(configURL: config, homeDirectory: directory.path)
        XCTAssertFalse(try store.readConfig().isEnabled)
        XCTAssertEqual(try SentinelEventLogStore.loadRecentEvents(from: config), [])
        try Data("{broken".utf8).write(to: config)
        XCTAssertThrowsError(try store.readConfig())
        XCTAssertThrowsError(try SentinelEventLogStore.loadRecentEvents(from: config))
        let observer = SentinelObserver(homeDirectory: directory.path)
        let anomalies = await observer.appAnomalies(using: DiskIndexCoordinator())
        XCTAssertNil(anomalies)
    }

    func testHundredsOfFoldersReportMonotonicProgress() async throws {
        let root = directory.path
        for id in 0..<205 {
            try FileManager.default.createDirectory(atPath: root + "/repo/" + String(id), withIntermediateDirectories: true)
        }
        let probe = FolderProbe()
        let collector = WorktreeFactCollector(homeDirectory: root)
        let items = await collector.collect(roots: [root], coordinator: DiskIndexCoordinator()) { done, total in
            await probe.record(done, total)
        }
        let steps = await probe.steps
        XCTAssertEqual(items.count, 205)
        XCTAssertEqual(steps.first, 0)
        XCTAssertEqual(steps.last, 205)
        XCTAssertGreaterThan(steps.count, 2)
        XCTAssertEqual(steps.sorted(), steps)
    }

    func testCoreRoutesPlaybooksToSentinel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let core = try String(contentsOf: root.appendingPathComponent("src/main.ferro"), encoding: .utf8)
        XCTAssertTrue(core.contains(#"screen == "sentinel_playbooks" { return "FerroDisk · Sentinel Playbooks" }"#))
        XCTAssertTrue(core.contains(#"screen == "sentinel_playbooks" || screen == "sentinel_activity" { return "sentinel" }"#))
        XCTAssertTrue(core.contains(#"st.screen == "sentinel_playbooks" || st.screen == "sentinel_activity""#))
    }
}

private actor MeasurementProbe {
    private(set) var starts = 0
    func record() { starts += 1 }
}

private actor FolderProbe {
    private(set) var steps: [Int] = []
    func record(_ done: Int, _ total: Int) {
        XCTAssertEqual(total, 205)
        steps.append(done)
    }
}
