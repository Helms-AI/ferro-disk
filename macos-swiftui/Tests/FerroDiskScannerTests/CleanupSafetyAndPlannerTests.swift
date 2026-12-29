import Foundation
import XCTest
@testable import FerroDiskScanner

final class CleanupSafetyAndPlannerTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-cleanup-planner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSafetyPolicyBlocksProtectedRootsSymlinksAndKeepPreferences() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeHome = tempDir.appendingPathComponent("FakeHome", isDirectory: true)
        let downloads = fakeHome.appendingPathComponent("Downloads", isDirectory: true)
        let trash = fakeHome.appendingPathComponent(".Trash", isDirectory: true)
        let keptDir = fakeHome.appendingPathComponent("KeptCache", isDirectory: true)
        let safeDir = fakeHome.appendingPathComponent("SafeCache", isDirectory: true)
        let symlinkToSystem = fakeHome.appendingPathComponent("EscapeLink")
        for url in [downloads, trash, keptDir, safeDir] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(atPath: symlinkToSystem.path, withDestinationPath: "/System/Library")

        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/System", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/System/Library", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/usr/bin", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/var/db/something", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: "/Applications", homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: fakeHome.path, homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: downloads.path, homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: trash.path, homeDirectory: fakeHome.path))
        XCTAssertNotNil(FerroSafetyPolicy.blockReason(for: symlinkToSystem.path, homeDirectory: fakeHome.path))
        XCTAssertNotNil(
            FerroSafetyPolicy.blockReason(
                for: keptDir.path,
                homeDirectory: fakeHome.path,
                keepSuppressedPaths: [keptDir.path]
            )
        )
        XCTAssertNil(
            FerroSafetyPolicy.blockReason(
                for: safeDir.path,
                homeDirectory: fakeHome.path,
                keepSuppressedPaths: [keptDir.path]
            )
        )
    }

    func testTwoPhasePlanDryRunConfirmGuardLiveTrashAndReplayRejection() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeHome = tempDir.appendingPathComponent("FakeHome", isDirectory: true)
        let targetFile = fakeHome.appendingPathComponent("stale-cache.bin")
        let historyURL = tempDir.appendingPathComponent("history.json")
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 8192).write(to: targetFile)

        let store = CleanupPlanTokenStore(ttlSeconds: 600)
        let plan = await store.createPlan(
            preset: nil,
            explicitPaths: [targetFile.path, "/System/Library"],
            homeDirectory: fakeHome.path,
            keepSuppressedPaths: [],
            maxScanSeconds: 5.0
        )

        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.items[0].path, targetFile.standardizedFileURL.path)
        XCTAssertEqual(plan.blocked.count, 1)
        XCTAssertFalse(plan.planToken.isEmpty)

        // 1. Dry-run leaves file untouched and writes a "Dry Run" receipt.
        let dryOutcome = try await store.consumeAndExecute(
            planToken: plan.planToken,
            dryRun: true,
            confirm: false,
            homeDirectory: fakeHome.path,
            keepSuppressedPaths: [],
            historyFileURL: historyURL
        )
        XCTAssertTrue(dryOutcome.dryRun)
        XCTAssertEqual(dryOutcome.status, "Dry Run")
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetFile.path))
        let dryHistory = try Data(contentsOf: historyURL)
        XCTAssertTrue(String(decoding: dryHistory, as: UTF8.self).contains("Dry Run"))

        // 2. Live execution without confirm == true fails cleanly and leaves file untouched.
        do {
            _ = try await store.consumeAndExecute(
                planToken: plan.planToken,
                dryRun: false,
                confirm: false,
                homeDirectory: fakeHome.path,
                keepSuppressedPaths: [],
                historyFileURL: historyURL
            )
            XCTFail("Expected confirmationRequired error")
        } catch let err as CleanupPlanError {
            XCTAssertEqual(err, .confirmationRequired)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: targetFile.path))

        // 3. Confirmed live execution moves target to macOS Trash and logs verified receipt.
        let liveOutcome = try await store.consumeAndExecute(
            planToken: plan.planToken,
            dryRun: false,
            confirm: true,
            homeDirectory: fakeHome.path,
            keepSuppressedPaths: [],
            historyFileURL: historyURL
        )
        XCTAssertFalse(liveOutcome.dryRun)
        XCTAssertEqual(liveOutcome.movedCount, 1)
        XCTAssertEqual(liveOutcome.failedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetFile.path))

        // 4. Reusing consumed token fails cleanly.
        do {
            _ = try await store.consumeAndExecute(
                planToken: plan.planToken,
                dryRun: false,
                confirm: true,
                homeDirectory: fakeHome.path,
                keepSuppressedPaths: [],
                historyFileURL: historyURL
            )
            XCTFail("Expected invalidOrExpiredToken error on replay")
        } catch let err as CleanupPlanError {
            XCTAssertEqual(err, .invalidOrExpiredToken)
        }
    }
}
