import FerroDiskScanner
import XCTest
@testable import FerroDisk

@MainActor
final class LivePageTests: XCTestCase {
    private let stats = VolumeIndexStats(
        rootPath: "/", volumeUUID: "volume", totalBytes: 0, totalFiles: 0, totalDirs: 1, restrictedDirs: 0,
        largeFileCount: 0, duplicateCandidateCount: 0, lastEventId: 7, revision: 4, isBuilding: false,
        isCatchingUp: false, isWatchingLive: true, lastUpdatedAt: .distantPast, sampleRestrictedPaths: []
    )

    func testIndexStatusWhileOffscreenOrStoppedDoesNotScheduleAListingRefresh() {
        let model = FerroAppModel(startServices: false)
        model.handleLiveIndexStatsUpdate(stats)
        XCTAssertEqual(model.liveIndexLastRefreshAt, .distantPast)
        XCTAssertEqual(model.bootIndexStats, stats)
        model.activeScreen = "files_large"
        model.largeScanWasStopped = true
        model.handleLiveIndexStatsUpdate(stats)
        XCTAssertEqual(model.liveIndexLastRefreshAt, .distantPast)
    }

    func testRepeatedIndexRevisionDoesNotQueryTheSamePageTwice() {
        let model = FerroAppModel(startServices: false)
        model.activeScreen = "storage_sunburst"
        model.handleLiveIndexStatsUpdate(stats)
        XCTAssertNotEqual(model.liveIndexLastRefreshAt, .distantPast)
        model.liveIndexLastRefreshAt = .distantPast
        model.handleLiveIndexStatsUpdate(stats)
        XCTAssertEqual(model.liveIndexLastRefreshAt, .distantPast)
    }

    func testCatchingUpIndexDoesNotAuthorizeAListing() {
        let model = FerroAppModel(startServices: false)
        model.activeScreen = "files_large"
        let stale = VolumeIndexStats(
            rootPath: "/", volumeUUID: "volume", totalBytes: 99, totalFiles: 3, totalDirs: 1, restrictedDirs: 0,
            largeFileCount: 1, duplicateCandidateCount: 0, lastEventId: 3, revision: 2, isBuilding: false,
            isCatchingUp: true, isWatchingLive: false, lastUpdatedAt: .distantPast, sampleRestrictedPaths: []
        )
        model.handleLiveIndexStatsUpdate(stale)
        XCTAssertEqual(model.liveIndexLastRefreshAt, .distantPast)
        XCTAssertFalse(model.largeFilesAreCurrent)
    }

    func testStoppedAppIndexStaysStoppedAfterNavigation() {
        let model = FerroAppModel(startServices: false)
        model.appsScanWasStopped = true
        model.navigate("system_apps")
        defer { model.stopAppIndexing() }
        XCTAssertFalse(model.isScanningApps)
    }
}
