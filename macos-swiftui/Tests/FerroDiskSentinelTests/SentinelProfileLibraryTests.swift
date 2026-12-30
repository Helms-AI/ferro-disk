import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelProfileLibraryTests: XCTestCase {
    private static let expectedStarterIds: Set<String> = [
        "dev-cache-hygiene",
        "inode-and-temp-guard",
        "worktree-janitor",
        "docker-and-simulators",
        "downloads-installer-sweep",
        "runaway-growth-sentinel",
        "low-disk-emergency-brake",
    ]

    private static let expectedHeavyweightIds: Set<String> = [
        "local-llm-models-watch",
        "bytedesk-snapshot-guard",
        "tart-vm-and-scratch-watch",
    ]

    func testBundledStarterAndHeavyweightProfileLibraryParsesValidatesAndRoundTrips() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent() // FerroDiskSentinelTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos-swiftui
            .deletingLastPathComponent() // ferro-disk root
        let profilesDir = repoRoot.appendingPathComponent("sentinel-profiles", isDirectory: true)

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: profilesDir.path),
            "Bundled sentinel-profiles directory must exist at \(profilesDir.path)"
        )

        let store = SentinelProfileStore(
            bundledDirectory: profilesDir,
            userDirectory: URL(fileURLWithPath: "/nonexistent-user-sentinel-\(UUID().uuidString)"),
            pluginDirectory: URL(fileURLWithPath: "/nonexistent-plugin-sentinel-\(UUID().uuidString)")
        )
        let loaded = store.loadAll()

        XCTAssertTrue(
            loaded.rejectedFiles.isEmpty,
            "All bundled profiles must pass strict TOML validation; rejected: \(loaded.rejectedFiles)"
        )

        let byId = Dictionary(uniqueKeysWithValues: loaded.profiles.map { ($0.id, $0) })
        let expectedAll = Self.expectedStarterIds.union(Self.expectedHeavyweightIds)
        XCTAssertEqual(Set(byId.keys), expectedAll, "Expected 7 starter + 3 heavyweight profiles")

        for profile in loaded.profiles {
            XCTAssertEqual(profile.schemaVersion, 1, "\(profile.id) must use schema_version = 1")
            XCTAssertEqual(profile.origin, .bundled, "\(profile.id) must declare origin = bundled")
            XCTAssertEqual(profile.mode, .observeOnly, "\(profile.id) must default to observe_only")
            XCTAssertFalse(profile.configUi.isEmpty, "\(profile.id) must ship typed config_ui fields")

            // Verify lossless encode -> decode round-trip
            let encoded = try SentinelTomlCodec.encode(profile)
            let roundTripped = try SentinelTomlCodec.decode(encoded, defaultOrigin: .bundled)
            XCTAssertEqual(roundTripped, profile, "\(profile.id) must round-trip losslessly")
        }

        // Heavyweight templates must be opt-in (enabled = false) by default
        for heavyId in Self.expectedHeavyweightIds {
            let profile = try XCTUnwrap(byId[heavyId])
            XCTAssertFalse(profile.enabled, "Heavyweight template '\(heavyId)' must default to enabled = false")
        }

        // Critical safety invariants on specific profiles
        let worktree = try XCTUnwrap(byId["worktree-janitor"])
        XCTAssertTrue(worktree.guards.requireGitCleanMerged)
        XCTAssertTrue(worktree.guards.requireNoOpenHandles)

        let bytedesk = try XCTUnwrap(byId["bytedesk-snapshot-guard"])
        XCTAssertTrue(bytedesk.guards.excludeGlobs.contains { $0.contains("secrets") })
        XCTAssertTrue(bytedesk.guards.excludeGlobs.contains { $0.contains("key") })

        let tart = try XCTUnwrap(byId["tart-vm-and-scratch-watch"])
        XCTAssertTrue(tart.guards.excludeGlobs.contains { $0.contains("secrets") })
    }
}
