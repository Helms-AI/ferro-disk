import Foundation
import XCTest
@testable import FerroDiskScanner

final class ScreenStateCacheStoreTests: XCTestCase {
    private struct SamplePayload: Codable, Sendable, Equatable {
        let title: String
        let count: Int
        let bytes: Int64
    }

    private struct OtherPayload: Codable, Sendable, Equatable {
        let tags: [String]
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferrodisk-screen-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testRoundTripAcrossFreshStoreInstances() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let key = ScreenCacheKey<SamplePayload>(screenId: "storage_cleanup", schemaVersion: 1)
        let savedAt = Date(timeIntervalSince1970: 1_767_000_000)
        let expected = SamplePayload(title: "Dev Caches", count: 42, bytes: 12_345_678_901)

        let writer = ScreenStateCacheStore(directoryURL: dir)
        let written = await writer.save(key, payload: expected, scopeKey: "Macintosh HD", at: savedAt)
        XCTAssertEqual(written.screenId, "storage_cleanup")
        XCTAssertEqual(written.schemaVersion, 1)
        XCTAssertEqual(written.scopeKey, "Macintosh HD")
        XCTAssertEqual(written.payload, expected)

        // Fresh store instance simulates cold app relaunch.
        let reader = ScreenStateCacheStore(directoryURL: dir)
        let loaded = await reader.load(key)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.screenId, "storage_cleanup")
        XCTAssertEqual(loaded?.schemaVersion, 1)
        XCTAssertEqual(loaded?.scopeKey, "Macintosh HD")
        XCTAssertEqual(loaded?.cachedAt.timeIntervalSince1970 ?? 0, savedAt.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertEqual(loaded?.payload, expected)
    }

    func testPerScreenFileIsolation() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ScreenStateCacheStore(directoryURL: dir)
        let keyA = ScreenCacheKey<SamplePayload>(screenId: "screen_a")
        let keyB = ScreenCacheKey<OtherPayload>(screenId: "screen_b")

        _ = await store.save(keyA, payload: SamplePayload(title: "Alpha", count: 1, bytes: 100))
        _ = await store.save(keyB, payload: OtherPayload(tags: ["fast", "cached"]))

        let loadedA = await store.load(keyA)
        let loadedB = await store.load(keyB)
        XCTAssertEqual(loadedA?.payload.title, "Alpha")
        XCTAssertEqual(loadedB?.payload.tags, ["fast", "cached"])

        await store.remove(keyA)
        let afterRemoveA = await store.load(keyA)
        let afterRemoveB = await store.load(keyB)
        XCTAssertNil(afterRemoveA)
        XCTAssertEqual(afterRemoveB?.payload.tags, ["fast", "cached"])
    }

    func testOverwriteUpdatesPayloadScopeAndTimestamp() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ScreenStateCacheStore(directoryURL: dir)
        let key = ScreenCacheKey<SamplePayload>(screenId: "files_large")
        let t1 = Date(timeIntervalSince1970: 1_767_000_000)
        let t2 = Date(timeIntervalSince1970: 1_767_000_500)

        _ = await store.save(key, payload: SamplePayload(title: "First", count: 3, bytes: 500), scopeKey: "/tmp/a", at: t1)
        _ = await store.save(key, payload: SamplePayload(title: "Second", count: 9, bytes: 9_000), scopeKey: "/tmp/b", at: t2)

        let loaded = await store.load(key)
        XCTAssertEqual(loaded?.payload, SamplePayload(title: "Second", count: 9, bytes: 9_000))
        XCTAssertEqual(loaded?.scopeKey, "/tmp/b")
        XCTAssertEqual(loaded?.cachedAt.timeIntervalSince1970 ?? 0, t2.timeIntervalSince1970, accuracy: 1.0)
    }

    func testSchemaVersionMismatchReturnsNil() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ScreenStateCacheStore(directoryURL: dir)
        let v1 = ScreenCacheKey<SamplePayload>(screenId: "storage_sunburst", schemaVersion: 1)
        let v2 = ScreenCacheKey<SamplePayload>(screenId: "storage_sunburst", schemaVersion: 2)

        _ = await store.save(v1, payload: SamplePayload(title: "Old", count: 5, bytes: 1_024))
        let mismatch = await store.load(v2)
        XCTAssertNil(mismatch, "Mismatched schemaVersion must safely return nil")
    }

    func testCorruptJsonSafelyReturnsNilAndRecoversOnNextSave() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let key = ScreenCacheKey<SamplePayload>(screenId: "system_health")
        let corruptURL = dir.appendingPathComponent("system_health.json")
        try Data("{ truncated json".utf8).write(to: corruptURL)

        let store = ScreenStateCacheStore(directoryURL: dir)
        let loadedCorrupt = await store.load(key)
        XCTAssertNil(loadedCorrupt)

        _ = await store.save(key, payload: SamplePayload(title: "Recovered", count: 6, bytes: 0))
        let recovered = await store.load(key)
        XCTAssertEqual(recovered?.payload.title, "Recovered")
    }

    func testClearAllRemovesAllCachedScreens() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ScreenStateCacheStore(directoryURL: dir)
        let keyA = ScreenCacheKey<SamplePayload>(screenId: "system_apps")
        let keyB = ScreenCacheKey<SamplePayload>(screenId: "system_startup")

        _ = await store.save(keyA, payload: SamplePayload(title: "Apps", count: 10, bytes: 200))
        _ = await store.save(keyB, payload: SamplePayload(title: "Startup", count: 4, bytes: 0))

        await store.clearAll()
        let loadedA = await store.load(keyA)
        let loadedB = await store.load(keyB)
        XCTAssertNil(loadedA)
        XCTAssertNil(loadedB)
    }

    func testScreenRefreshPolicyFirstVisitCooldownAndReset() {
        var policy = ScreenRefreshPolicy()
        let t0 = Date(timeIntervalSince1970: 1_767_000_000)

        // First visit always refreshes.
        XCTAssertTrue(policy.shouldAutoRefresh(screenId: "system_apps", now: t0, cooldownSeconds: 30))
        policy.markRefreshed(screenId: "system_apps", at: t0)

        // Within cooldown: suppresses redundant rapid tab-switch churn.
        XCTAssertFalse(policy.shouldAutoRefresh(screenId: "system_apps", now: t0.addingTimeInterval(15), cooldownSeconds: 30))

        // At/after cooldown: refreshes again.
        XCTAssertTrue(policy.shouldAutoRefresh(screenId: "system_apps", now: t0.addingTimeInterval(30), cooldownSeconds: 30))

        // Another screen is tracked independently.
        XCTAssertTrue(policy.shouldAutoRefresh(screenId: "system_health", now: t0.addingTimeInterval(5), cooldownSeconds: 30))

        // Reset forces immediate refresh.
        policy.reset(screenId: "system_apps")
        XCTAssertTrue(policy.shouldAutoRefresh(screenId: "system_apps", now: t0.addingTimeInterval(5), cooldownSeconds: 30))
    }
}
