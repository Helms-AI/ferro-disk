import FerroDiskScanner
import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class DuplicateSafetyTests: XCTestCase {
    func testFolderScanSkipsExcludedSubtreesAndLocksResultsUntilComplete() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = directory.appendingPathComponent("scan")
        let ignored = root.appendingPathComponent("ignored")
        try FileManager.default.createDirectory(at: ignored, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested/cache"), withIntermediateDirectories: true)
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: directory), startServices: false)
        let bytes = Data(repeating: 0x4B, count: 230_000)
        for path in ["first", "second", "ignored/third", "nested/cache/fourth"] {
            try bytes.write(to: root.appendingPathComponent(path))
        }
        let results = await LiveSystemEngine.shared.scanDuplicatesStreaming(
            rootPath: root.path, minBytes: 100, includeHidden: true, excludedPatterns: ["ignored", "nested/cache"],
            maxConcurrency: 1, onProgress: { _, _ in }
        )
        let group = try XCTUnwrap(results.first)
        XCTAssertEqual(Set(group.copies.map { URL(fileURLWithPath: $0.path).lastPathComponent }), ["first", "second"])
        let validated = await LiveSystemEngine.shared.verifyDuplicateCopies(group)
        XCTAssertEqual(validated?.count, 2)
        let changed = try XCTUnwrap(group.copies.first)
        let live = try XCTUnwrap(FileIdentity.read(path: changed.path))
        let newFraction: Double = live.modifiedNanoseconds < 500_000_000 ? 0.75 : 0.25
        let different = Date(timeIntervalSince1970: Double(live.modifiedSeconds) + newFraction)
        XCTAssertFalse(live.matchesModifiedDate(different), "A same-second replacement must invalidate the scan")
        try Data(repeating: 0x41, count: bytes.count).write(to: URL(fileURLWithPath: changed.path))
        let rechecked = await LiveSystemEngine.shared.verifyDuplicateCopies(group)
        XCTAssertNil(rechecked, "The same file size does not establish that a copy is still identical")
        model.duplicateClusters = results
        XCTAssertFalse(model.canRemoveDuplicates, "Restored results must be read-only")
        model.startDuplicateScan(root: root.path)
        XCTAssertFalse(model.canRemoveDuplicates)
        model.stopDuplicateScan()
        XCTAssertFalse(model.canRemoveDuplicates)
        model.navigate("files_duplicates")
        XCTAssertFalse(model.isScanningDuplicates)
    }

    func testUnavailableRootDoesNotPublishAnEmptyVerifiedResult() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: directory), startServices: false)
        model.activeScreen = "files_duplicates"
        model.startDuplicateScan(root: directory.appendingPathComponent("missing").path)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.duplicatePageBusy, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.duplicatePageBusy)
        XCTAssertFalse(model.hasCurrentDuplicateResult)
        XCTAssertFalse(model.canRemoveDuplicates)
        XCTAssertFalse(model.duplicateScanProgressText.hasPrefix("No duplicates"))
        model.activeScreen = "files_large"
        model.startLargeFileScan(root: directory.appendingPathComponent("missing").path)
        while model.largeScanProgress.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.largeScanProgress.isRunning)
        XCTAssertFalse(model.largeFilesAreCurrent)
    }
}
