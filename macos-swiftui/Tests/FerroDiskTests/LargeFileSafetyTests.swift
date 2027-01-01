import FerroDiskScanner
import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class LargeFileSafetyTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let timestamp = Date(timeIntervalSince1970: 1_700_000_000.25)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func scan() async throws -> LargeFileItem {
        let rows = await LiveSystemEngine.shared.scanLargeFiles(
            rootPath: root.path, minBytes: 1, includeHidden: true, excludedPatterns: [], maxConcurrency: 1,
            onProgress: { _, _ in }
        )
        return try XCTUnwrap(rows.first)
    }

    func testSameDateReplacementAndTypeChangeAreRejected() async throws {
        let file = root.appendingPathComponent("sample")
        let data = Data(repeating: 3, count: 16_384)
        try data.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
        let row = try await scan()
        XCTAssertNotNil(FileIdentity.matchingLargeFile(row))
        try FileManager.default.setAttributes([.modificationDate: timestamp.addingTimeInterval(0.3)], ofItemAtPath: file.path)
        XCTAssertNil(FileIdentity.matchingLargeFile(row), "Subsecond changes must invalidate the row")
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
        XCTAssertNil(FileIdentity.matchingLargeFile(row), "A different inode must not inherit a stale selection")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: file.path)
        XCTAssertNil(FileIdentity.matchingLargeFile(row), "An ordinary file must never authorize a directory")
    }

    func testSparseFileUsesAllocatedBytesAndPackageUsesItsTreeTotal() async throws {
        let file = root.appendingPathComponent("sparse")
        try Data(repeating: 4, count: 16_384).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 8 * 1024 * 1024)
        try handle.close()
        let row = try await scan()
        let live = try XCTUnwrap(FileIdentity.matchingLargeFile(row))
        XCTAssertGreaterThan(live.size, row.bytes)
        let config = VolumeIndexConfig(largeFileThresholdBytes: 1, duplicateMinBytes: 1, purpose: .analysis)
        let index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: root.path, config: config, maxConcurrency: 1))
        let indexed = try XCTUnwrap(index.largeFiles(under: root.path, minimumBytes: 1)?.first)
        var indexedRow = LargeFileItem(id: indexed.path, name: indexed.name, path: indexed.path, bytes: indexed.bytes,
                                       kind: "Other", modified: indexed.modifiedDate)
        XCTAssertNil(FileIdentity.matchingLargeFile(indexedRow), "An old cache row has no inode provenance")
        indexedRow.source = .file(inode: indexed.inode, logicalBytes: nil)
        XCTAssertEqual(FileIdentity.matchingLargeFile(indexedRow), live)
        indexedRow.source = .file(inode: indexed.inode, logicalBytes: indexed.bytes)
        XCTAssertNil(FileIdentity.matchingLargeFile(indexedRow), "A changed logical length must fail validation")
        try FileManager.default.removeItem(at: file)
        let package = root.appendingPathComponent("Fixture.app")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        try Data(repeating: 4, count: 16_384).write(to: package.appendingPathComponent("binary"))
        let packageRow = try await scan()
        XCTAssertEqual(packageRow.kind, "Package")
        XCTAssertNotNil(FileIdentity.matchingLargeFile(packageRow))
    }

    func testConfirmationExpiresOnNavigationModeChangeRefreshAndReplacement() async throws {
        let file = root.appendingPathComponent("item")
        let data = Data(repeating: 6, count: 1_100_000)
        try data.write(to: file)
        let cache = ScreenStateCacheStore(directoryURL: root)
        let model = FerroAppModel(screenCache: cache, startServices: false)
        model.activeScreen = "files_large"
        model.largeFileMinMB = 1
        model.deletionMode = "trash"
        model.startLargeFileScan(root: root.path)
        let deadline = ContinuousClock.now + .seconds(5)
        while model.largeScanProgress.isRunning && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        // Wait for the detached write before the fixture directory is removed.
        while await cache.load(ScreenCacheRegistry.fileRadar) == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let row = try XCTUnwrap(model.largeFiles.first)
        let request = try XCTUnwrap(model.largeFileRequest(for: row))
        let ready = await request.prepare()
        let plan = try XCTUnwrap(ready)
        XCTAssertTrue(model.canConfirmLargeFileRemoval(plan))
        model.activeScreen = "files_duplicates"
        XCTAssertFalse(model.canConfirmLargeFileRemoval(plan))
        model.activeScreen = "files_large"
        model.deletionMode = "dry_run"
        XCTAssertFalse(model.canConfirmLargeFileRemoval(plan))
        model.deletionMode = "trash"
        model.largeFiles = []
        XCTAssertFalse(model.canConfirmLargeFileRemoval(plan))
        model.largeFiles = [row]
        try data.write(to: file, options: .atomic)
        XCTAssertFalse(FileIdentity.validate([row.path], expected: [row.path: plan.identity]))
        model.startLargeFileScan(root: root.path)
        XCTAssertFalse(model.canConfirmLargeFileRemoval(plan))
        model.largeFiles = []
        model.stopLargeFileScan()
    }
}
