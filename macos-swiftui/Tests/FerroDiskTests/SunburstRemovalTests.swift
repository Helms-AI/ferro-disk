import FerroDiskScanner
import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class SunburstRemovalTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { root.appendingPathComponent("original") }

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(repeating: 8, count: 16_384).write(to: file)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func row(_ url: URL) throws -> FolderSlice {
        let identity = try XCTUnwrap(FileIdentity.read(path: url.path))
        return FolderSlice(id: url.path, name: url.lastPathComponent, path: url.path,
                           bytes: identity.allocatedBytes, isDirectory: identity.isDirectory, fileCount: 1)
    }

    func testStagingRequiresCompletedListingAndClearsOnNavigationAndStop() async throws {
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: root), startServices: false)
        model.activeScreen = "storage_sunburst"
        model.sunburstRoot = root.path
        let slice = try row(file)
        model.sunburstSlices = [slice]
        await model.toggleSunburstStage(slice)
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty, "Restored slices are read-only")
        model.applySunburstListing([slice], scope: model.sunburstScope)
        await model.toggleSunburstStage(slice)
        XCTAssertTrue(model.stagedSunburstPaths.contains(slice.path))
        model.navigate("other")
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
        model.activeScreen = "storage_sunburst"
        await model.toggleSunburstStage(slice)
        model.sunburstSlices = []
        model.isAnalyzingSunburst = true
        model.stopSunburstAnalysis()
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
        await model.toggleSunburstStage(slice)
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
    }

    func testChangedScopeListingIdentityAndSelectionExpireApproval() async throws {
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: root), startServices: false)
        model.activeScreen = "storage_sunburst"
        model.sunburstRoot = root.path
        model.deletionMode = "trash"
        let slice = try row(file)
        model.applySunburstListing([slice], scope: model.sunburstScope)
        await model.toggleSunburstStage(slice)
        let original = try XCTUnwrap(model.sunburstConfirmation)
        model.deletionMode = "dry_run"
        XCTAssertNotEqual(model.sunburstConfirmation, original)
        model.deletionMode = "trash"
        model.sunburstRoot = root.appendingPathComponent("another").path
        XCTAssertNil(model.sunburstConfirmation)
        model.sunburstRoot = root.path
        await model.toggleSunburstStage(slice)
        await model.toggleSunburstStage(slice)
        XCTAssertNotEqual(model.sunburstConfirmation, original)
        let current = try XCTUnwrap(model.sunburstConfirmation)
        try Data(repeating: 9, count: 16_384).write(to: file, options: .atomic)
        XCTAssertFalse(FileIdentity.validate(current.paths, expected: current.identities))
        model.applySunburstListing([], scope: model.sunburstScope)
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
        XCTAssertNil(model.sunburstConfirmation)
        model.trashStagedSunburst(current)
        XCTAssertNotNil(model.statusToast)
    }

    func testCannotStageOutsideCurrentDirectoryOrDuringRescan() async throws {
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: root), startServices: false)
        model.activeScreen = "storage_sunburst"
        model.sunburstRoot = root.appendingPathComponent("nested").path
        try FileManager.default.createDirectory(atPath: model.sunburstRoot, withIntermediateDirectories: true)
        let slice = try row(file)
        model.applySunburstListing([slice], scope: model.sunburstScope)
        await model.toggleSunburstStage(slice)
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
        model.sunburstRoot = root.path
        model.applySunburstListing([slice], scope: model.sunburstScope)
        await model.toggleSunburstStage(slice)
        XCTAssertNotNil(model.sunburstConfirmation)
        model.analyzeSunburst(at: root.path, forceRescan: true)
        XCTAssertTrue(model.stagedSunburstPaths.isEmpty)
        XCTAssertNil(model.sunburstConfirmation)
        model.sunburstSlices = []
        model.stopSunburstAnalysis()
    }
}
