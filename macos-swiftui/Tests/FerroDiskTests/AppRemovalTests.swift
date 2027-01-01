import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class AppRemovalTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Fixture.app"), withIntermediateDirectories: true)
        try Data("preferences".utf8).write(to: root.appendingPathComponent("settings"))
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func app(extra: String = "settings") -> InstalledAppRecord {
        let path = root.appendingPathComponent("Fixture.app").path
        let support = root.appendingPathComponent(extra).path
        return InstalledAppRecord(id: path, name: "Fixture", path: path, bundleId: "example.fixture", totalBytes: 8192,
                                  footprints: [AppFootprintItem(id: path, label: "Bundle", path: path, bytes: 4096, scanInode: FileIdentity.read(path: path)?.inode),
                                               AppFootprintItem(id: support, label: "Settings", path: support, bytes: 4096, scanInode: FileIdentity.read(path: support)?.inode)])
    }

    func testCachedScanningAndStoppedRowsCannotAuthorizeRemoval() {
        let model = FerroAppModel(startServices: false)
        model.activeScreen = "system_apps"
        let row = app()
        model.installedApps = [row]
        XCTAssertNil(model.appRemovalRequest(for: row))
        model.isScanningApps = true
        XCTAssertNil(model.appRemovalRequest(for: row))
        model.stopAppIndexing()
        XCTAssertNil(model.appRemovalRequest(for: row))
    }

    func testApprovalIsBoundToCompletedIndexSelectionModeAndExactPaths() async throws {
        let model = FerroAppModel(startServices: false)
        model.activeScreen = "system_apps"
        model.deletionMode = "trash"
        let row = app()
        model.applyCompletedAppIndex([row])
        let request = try XCTUnwrap(model.appRemovalRequest(for: row))
        let ready = await request.prepare()
        let plan = try XCTUnwrap(ready)
        XCTAssertTrue(model.canConfirmAppRemoval(plan, selected: row))
        XCTAssertFalse(model.canConfirmAppRemoval(plan, selected: nil))
        XCTAssertFalse(model.canConfirmAppRemoval(plan, selected: app(extra: "other")))
        model.deletionMode = "dry_run"
        XCTAssertFalse(model.canConfirmAppRemoval(plan, selected: row))
        model.deletionMode = "trash"
        model.installedApps = [app(extra: "other")]
        XCTAssertFalse(model.canConfirmAppRemoval(plan, selected: row))
        model.applyCompletedAppIndex([row])
        XCTAssertFalse(model.canConfirmAppRemoval(plan, selected: row))
        try Data("replacement".utf8).write(to: root.appendingPathComponent("settings"), options: .atomic)
        XCTAssertFalse(FileIdentity.validate(request.paths, expected: plan.identities))
        let changed = await request.prepare()
        XCTAssertNil(changed)
    }
}
