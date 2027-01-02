import FerroDiskScanner
import FerroDiskSentinel
import XCTest
@testable import FerroDisk

@MainActor
final class SentinelRefreshTests: XCTestCase {
    func testUnverifiedProtectionNeverReportsOffOrZeroProfiles() async {
        let model = FerroAppModel(startServices: false)
        XCTAssertFalse(model.sentinelDaemonStatusLine.contains("Off"))
        XCTAssertFalse(model.sentinelDaemonStatusLine.contains("0 profiles"))
        XCTAssertTrue(model.sentinelDaemonStatusLine.contains("Checking"))
    }

    func testCancellationAfterConfigReadDoesNotAuthorizeEdits() async throws {
        let model = FerroAppModel(startServices: false)
        let probe = RefreshProbe()
        model.sentinelReader = .fixture(probe: probe)
        model.refreshSentinelState()
        for _ in 0..<200 where !model.sentinelPage.ready(.service) { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(model.sentinelPage.ready(.service))
        let task = model.sentinelRefreshTask
        task?.cancel()
        await task?.value
        XCTAssertFalse(model.sentinelCanEdit)
        XCTAssertFalse(model.isSentinelRefreshing)
        XCTAssertNotEqual(model.sentinelProtectionLabel, "Protected")
    }

    func testSiblingTabsShareEmptyReadWhileDaemonIsDelayedAndAfterCompletion() async throws {
        let model = FerroAppModel(startServices: false)
        let probe = RefreshProbe()
        model.sentinelReader = .fixture(probe: probe)
        let tabs = ["overview", "profiles", "proposals", "activity", "playbooks"]
        for _ in 0..<2 { for tab in tabs { model.navigate("sentinel_" + tab) } }
        XCTAssertTrue(model.isSentinelRefreshing)
        XCTAssertFalse(model.sentinelCanEdit)
        for _ in 0..<100 where model.sentinelHeadroom == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.sentinelHeadroom?.tier, .emergency)
        XCTAssertTrue(model.isSentinelRefreshing)
        await probe.finish()
        await model.sentinelRefreshTask?.value
        XCTAssertFalse(model.isSentinelRefreshing)
        XCTAssertEqual(model.sentinelProtectionLabel, "Paused")
        XCTAssertTrue(model.sentinelPage.hasValue(.events))
        for tab in tabs { model.navigate("sentinel_" + tab) }
        XCTAssertFalse(model.isSentinelRefreshing)
        let starts = await probe.starts
        XCTAssertEqual(starts, 1)
        await probe.fail()
        model.refreshSentinelState()
        await model.sentinelRefreshTask?.value
        XCTAssertFalse(model.sentinelCanEdit)
        XCTAssertTrue(model.sentinelPage.failed.contains(.service))
        XCTAssertEqual(model.sentinelHeadroom?.tier, .emergency)
        XCTAssertTrue(model.sentinelPage.failed.contains(.headroom))
    }

    func testTheOverviewMeasuresAgainOnceWhenTheIndexIsReady() async {
        let model = FerroAppModel(startServices: false)
        let probe = RefreshProbe()
        await probe.finish()
        model.sentinelReader = .fixture(probe: probe)
        model.handleLiveIndexStatsUpdate(.fixture(revision: 1, isBuilding: true))
        model.navigate("sentinel_overview")
        await model.sentinelRefreshTask?.value
        var starts = await probe.starts
        XCTAssertEqual(starts, 1)

        model.handleLiveIndexStatsUpdate(.fixture(revision: 2, isBuilding: true))
        XCTAssertFalse(model.isSentinelRefreshing)
        model.handleLiveIndexStatsUpdate(.fixture(revision: 3, isBuilding: false))
        await model.sentinelRefreshTask?.value
        model.handleLiveIndexStatsUpdate(.fixture(revision: 4, isBuilding: false))
        await model.sentinelRefreshTask?.value
        starts = await probe.starts
        XCTAssertEqual(starts, 2)
    }
}

private extension VolumeIndexStats {
    static func fixture(revision: UInt64, isBuilding: Bool) -> Self {
        Self(
            rootPath: "/", volumeUUID: "fixture", totalBytes: 1, totalFiles: 1, totalDirs: 1, restrictedDirs: 0,
            largeFileCount: 0, duplicateCandidateCount: 0, lastEventId: 1, revision: revision, isBuilding: isBuilding,
            isCatchingUp: false, isWatchingLive: !isBuilding, lastUpdatedAt: Date(), sampleRestrictedPaths: [])
    }
}

private actor RefreshProbe {
    var starts = 0
    var done = false
    var failing = false
    func finish() { done = true }
    func fail() { failing = true }
    func wait() async {
        starts += 1
        while !done && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

private extension SentinelPageReader {
    static func fixture(probe: RefreshProbe) -> Self {
        Self(
            service: {
                if await probe.failing { return nil }
                var config = SentinelConfig.default
                config.isEnabled = true
                return SentinelServiceSnapshot(config: config, status: .enabled)
            },
            headroom: {
                if await probe.failing { return nil }
                return SentinelHeadroomStatus(mountPoint: "/", volumeName: "Fixture", totalBytes: 100, availableBytes: 3)
            },
            daemon: {
                await probe.wait()
                return SentinelDaemonStatus(
                    pid: 123, rssBytes: 0, cpuPercent: 0, isEnabled: true, globalMode: .observeOnly,
                    serviceStatus: .enabled, indexRevision: 1, profileCount: 0, enabledProfileCount: 0,
                    pendingProposalCount: 0, headroom: nil, recentAnomalies: [], uptimeSeconds: 1,
                    pausedReason: "Battery")
            },
            profiles: { SentinelProfileLoadResult(profiles: [], rejectedFiles: []) },
            events: { [] }, proposals: { [] }, anomalies: { [] },
            recipes: { SentinelRecipeSnapshot(findings: [], allowed: [:], kept: [], rejectedFiles: 0) })
    }
}
