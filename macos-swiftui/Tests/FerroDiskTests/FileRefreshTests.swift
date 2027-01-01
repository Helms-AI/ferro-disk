import XCTest
import FerroDiskScanner
@testable import FerroDisk

@MainActor
final class FileRefreshTests: XCTestCase {
    func testRestoreSkipsUnopenedDuplicatesAndHonorsDefaultScope() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ScreenStateCacheStore(directoryURL: dir)
        let model = FerroAppModel(screenCache: store, startServices: false)
        XCTAssertEqual(model.largeScanRoot, model.resolvedDefaultScanScope)
        let payload = DuplicatesCachePayload(rootPath: model.duplicateScanRoot, minKB: model.duplicateMinKB,
                                             clusters: [], progressText: "No duplicates")
        await store.save(ScreenCacheRegistry.duplicates, payload: payload)
        await model.hydrateStartupCaches()
        XCTAssertNil(model.screenCachedAt["files_duplicates"])
        XCTAssertTrue(model.duplicateScanProgressText.isEmpty)
    }

    func testStoppedScansAreNotRestartedOnTabReturn() {
        let model = FerroAppModel(startServices: false)
        model.duplicateScanWasStopped = true
        model.largeScanWasStopped = true
        model.duplicateScanRoot = "/dev/null"
        model.largeScanRoot = "/dev/null"
        defer { model.stopDuplicateScan(); model.stopLargeFileScan() }
        model.navigate("files_duplicates")
        XCTAssertFalse(model.isScanningDuplicates)
        model.navigate("files_large")
        XCTAssertFalse(model.largeScanProgress.isRunning)
    }

    func testKeeperRulesKeepExactlyOneAndHandleMissingCopies() {
        let now = Date()
        let copies = [DuplicateCopy(id: "a", path: "/files/older", modified: now, bytes: 10),
                      DuplicateCopy(id: "b", path: "/files/b", modified: now.addingTimeInterval(1), bytes: 10)]
        let group = DuplicateCluster(id: "k", name: "file", eachBytes: 10, copies: copies)
        XCTAssertEqual(FerroAppModel.removableCopyPaths(in: group, rule: "oldest"), ["/files/b"])
        for rule in ["newest", "shortest"] {
            XCTAssertEqual(FerroAppModel.removableCopyPaths(in: group, rule: rule), ["/files/older"])
        }
        let empty = DuplicateCluster(id: "none", name: "file", eachBytes: 10, copies: [])
        XCTAssertNil(FerroAppModel.keptCopyId(in: empty, rule: "newest"))
    }

    func testSummaryDoesNotOfferRemovalOrInventMissingCopyRows() {
        var summary = DuplicateCluster(id: "cached", name: "saved", eachBytes: 10, copies: [])
        summary.savedCopyCount = 860
        XCTAssertEqual(summary.copyCount, 860)
        XCTAssertEqual(summary.wastedBytes, 8590)
        XCTAssertNil(FerroAppModel.keptCopyId(in: summary, rule: "oldest"))
        XCTAssertEqual(FerroAppModel.removableCopyPaths(in: summary, rule: "oldest"), [])
    }

    func testIsolatedModelDoesNotSaveRemovalMode() {
        let model = FerroAppModel(startServices: false)
        let key = "ferro.deletionMode"
        let original = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(original, forKey: key) }
        model.deletionMode = original == "dry_run" ? "trash" : "dry_run"
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), original)
    }
}
