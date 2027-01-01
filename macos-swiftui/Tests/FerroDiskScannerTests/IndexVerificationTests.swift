import CoreServices
import Foundation
import XCTest
@testable import FerroDiskScanner

/// The saved index must keep up with a busy disk, and one lost event must
/// never cost a whole-disk rescan that saves nothing until it ends.
final class IndexVerificationTests: XCTestCase {
    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.withLock { value += 1 } }
        var current: Int { lock.withLock { value } }
    }

    private struct Fixture {
        let root: URL
        let storage: URL
        let path: String
        var snapshot: URL { VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: storage) }
    }

    private let loss = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagMustScanSubDirs)

    private func makeFixture(directories: Int = 3) throws -> Fixture {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("verify-" + UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("root", isDirectory: true)
        for i in 0..<directories {
            let dir = root.appendingPathComponent("d\(i)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data([1]).write(to: dir.appendingPathComponent("first"))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        return Fixture(root: root, storage: base.appendingPathComponent("storage", isDirectory: true),
                       path: VolumeDiskIndex.canonicalizePath(root.path))
    }

    /// A saved index old enough that the coordinator may check it again.
    private func saveIndex(_ fixture: Fixture) throws -> VolumeDiskIndex {
        var index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: fixture.path))
        index.pendingWork.lastFullCheck = 0
        try index.save(to: fixture.snapshot)
        return index
    }

    private func eventually(_ condition: () async -> Bool) async throws -> Bool {
        // Generous, because other work on the machine can slow a test down.
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }

    func testEventMarkerAdvancesWhileABusyFolderCoolsDown() {
        var queue = AdaptiveBurstCoalescer(canonicalizePath: { $0 })
        var throttle = HotDirectoryThrottle(policy: .default)
        _ = throttle.record(duration: 5, forPath: "/busy", isSubtree: false, now: 100)
        queue.ingest(FSEventsBatch(paths: ["/busy", "/quiet"], flags: [0, 0], eventIds: [41, 42]), now: 100)
        let plan = queue.drain(now: 101, throttle: throttle)
        XCTAssertEqual(plan.dirtyDirs, ["/quiet"])
        XCTAssertEqual(plan.maxEventId, 42, "A cooling folder must not pin the saved marker")
        XCTAssertEqual(queue.pendingDirtyPathCount, 1)
    }

    func testDroppedEventsKeepTheChangesThatDidArrive() {
        var queue = AdaptiveBurstCoalescer(canonicalizePath: { $0 })
        queue.ingest(FSEventsBatch(paths: ["/a", "/", "/b"], flags: [0, loss, 0], eventIds: [1, 2, 3]), now: 1)
        let plan = queue.drain()
        XCTAssertTrue(plan.needsFullRescan)
        XCTAssertEqual(plan.dirtyDirs, ["/a", "/b"])
        XCTAssertEqual(plan.maxEventId, 3)
    }

    func testLostEventsAreRepairedInPlaceWithoutAFullBuild() async throws {
        let fixture = try makeFixture()
        let index = try saveIndex(fixture)
        // Nothing reports these changes: only a check of each folder finds them.
        try Data([1]).write(to: fixture.root.appendingPathComponent("d0/second"))
        try FileManager.default.removeItem(at: fixture.root.appendingPathComponent("d1"))
        let builds = Count()
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage, startLiveWatcher: false,
            fullBuildExecutor: { _, _, _, _, _ in builds.increment(); return nil })
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        await coordinator.ingestBatch(FSEventsBatch(paths: [fixture.path], flags: [loss],
                                                    eventIds: [index.lastEventId + 1]), forRoot: fixture.path)
        await coordinator.flushPendingEvents(forRoot: fixture.path)
        let repaired = try await eventually {
            let stats = await coordinator.stats(forRoot: fixture.path)
            return stats?.totalFiles == 3 && stats?.totalDirs == 2
        }
        XCTAssertTrue(repaired)
        XCTAssertEqual(builds.current, 0)
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testIndexIsSavedAfterLostEvents() async throws {
        let fixture = try makeFixture()
        let index = try saveIndex(fixture)
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage, startLiveWatcher: false,
            fullBuildExecutor: { _, _, _, _, _ in nil })
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        await coordinator.ingestBatch(FSEventsBatch(paths: [fixture.path, fixture.path + "/d0"], flags: [loss, 0],
            eventIds: [index.lastEventId + 1, index.lastEventId + 2]), forRoot: fixture.path)
        await coordinator.flushPendingEvents(forRoot: fixture.path)
        let saved = try await eventually {
            await coordinator.flushCheckpoints()
            return VolumeDiskIndex.load(from: fixture.snapshot)?.lastEventId == index.lastEventId + 2
        }
        XCTAssertTrue(saved)
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testCheckContinuesAfterARestart() async throws {
        let fixture = try makeFixture(directories: 40)
        _ = try saveIndex(fixture)
        var index = try XCTUnwrap(VolumeDiskIndex.load(from: fixture.snapshot))
        index.pendingWork.lastFullCheck = 0
        index.noteLostEvents()
        XCTAssertNil(index.beginCheckIfDue())
        index.continueCheck(ledger: .init()) { true }
        index.continueCheck(ledger: .init()) { true }
        try index.save(to: fixture.snapshot)
        let resumed = try XCTUnwrap(VolumeDiskIndex.load(from: fixture.snapshot))
        XCTAssertEqual(resumed.pendingWork.checkNext, 2)
        XCTAssertEqual(resumed.pendingWork.checkEnd, 41)

        for i in 0..<40 { try Data([1]).write(to: fixture.root.appendingPathComponent("d\(i)/late")) }
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage, startLiveWatcher: false,
                                               stepSeconds: 0)
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        let finished = try await eventually {
            await coordinator.slotDiagnostics(forRoot: fixture.path)?.isFullRescanPending == false
        }
        XCTAssertTrue(finished)
        let stats = await coordinator.stats(forRoot: fixture.path)
        // One folder was read before the restart. Its event would report it.
        XCTAssertEqual(stats?.totalFiles, 79)
        XCTAssertNil(stats?.checkProgress)
        let saved = VolumeDiskIndex.load(from: fixture.snapshot)
        XCTAssertEqual(saved?.pendingWork.isChecking, false)
        XCTAssertGreaterThan(saved?.pendingWork.lastFullCheck ?? 0, 0)
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testLiveUpdatesRunDuringACheck() async throws {
        let fixture = try makeFixture(directories: 150)
        var index = try saveIndex(fixture)
        index.pendingWork.lastFullCheck = 0
        index.noteLostEvents()
        try index.save(to: fixture.snapshot)
        let updates = Count()
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage,
            coalescerConfiguration: .init(normalDebounceSeconds: 0.1, burstDebounceSeconds: 0.1),
            startLiveWatcher: false, stepSeconds: 0,
            reconcileExecutor: { index, _, _, _, _, _ in
                updates.increment()
                return .init(updated: index, didChange: false, nextDirty: false, didCheckpoint: false, sawHistoryDone: false)
            })
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        try await Task.sleep(for: .milliseconds(100))
        await coordinator.ingestBatch(FSEventsBatch(paths: [fixture.path + "/d0"], flags: [0], eventIds: [1]),
                                      forRoot: fixture.path)
        let ranFirst = try await eventually { updates.current == 1 }
        let pending = await coordinator.slotDiagnostics(forRoot: fixture.path)?.isFullRescanPending
        XCTAssertTrue(ranFirst)
        XCTAssertEqual(pending, true, "The update must not wait for the whole check")
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testCheckFinishesWhileChangesNeverStop() async throws {
        let fixture = try makeFixture(directories: 20)
        var index = try saveIndex(fixture)
        index.pendingWork.lastFullCheck = 0
        index.noteLostEvents()
        try index.save(to: fixture.snapshot)
        let root = fixture.path
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage,
            coalescerConfiguration: .init(normalDebounceSeconds: 0.02, burstDebounceSeconds: 0.02),
            startLiveWatcher: false, stepSeconds: 0,
            reconcileExecutor: { index, _, _, _, _, _ in
                // Another change always arrives before this update ends.
                try? await Task.sleep(for: .milliseconds(20))
                return .init(updated: index, didChange: false, nextDirty: false, didCheckpoint: false, sawHistoryDone: false)
            })
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: root)
        let changes = Task {
            while !Task.isCancelled {
                await coordinator.ingestBatch(FSEventsBatch(paths: [root + "/d0"], flags: [0], eventIds: [1]), forRoot: root)
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        let finished = try await eventually {
            await coordinator.slotDiagnostics(forRoot: root)?.isFullRescanPending == false
        }
        changes.cancel()
        XCTAssertTrue(finished)
        await coordinator.disableVolume(rootPath: root)
    }

    func testALongCatchUpIsSavedInSteps() async throws {
        let fixture = try makeFixture(directories: 30)
        let index = try saveIndex(fixture)
        for i in 0..<30 { try Data([1]).write(to: fixture.root.appendingPathComponent("d\(i)/late")) }
        let first = DiskIndexCoordinator(baseDirectory: fixture.storage,
            coalescerConfiguration: .init(normalDebounceSeconds: 600, burstDebounceSeconds: 600),
            startLiveWatcher: false, stepSeconds: 0)
        await first.setScanPriority(.high)
        await first.enableVolume(rootPath: fixture.path)
        await first.ingestBatch(FSEventsBatch(paths: (0..<30).map { fixture.path + "/d\($0)" },
            flags: Array(repeating: 0, count: 30),
            eventIds: (1...30).map { index.lastEventId + UInt64($0) }), forRoot: fixture.path)
        let started = try await eventually {
            await first.flushPendingEvents(forRoot: fixture.path)
            return (await first.stats(forRoot: fixture.path)?.totalFiles ?? 0) > 30
        }
        XCTAssertTrue(started)
        let partial = await first.stats(forRoot: fixture.path)?.totalFiles ?? 0
        XCTAssertLessThan(partial, 60, "One step must not read the whole backlog")
        // Save, then abandon this session as a crash would.
        await first.flushCheckpoints()
        let saved = try XCTUnwrap(VolumeDiskIndex.load(from: fixture.snapshot))
        XCTAssertEqual(saved.lastEventId, index.lastEventId + 30)
        XCTAssertEqual(saved.pendingWork.directories.count, 60 - Int(partial))

        let second = DiskIndexCoordinator(baseDirectory: fixture.storage,
            coalescerConfiguration: .init(normalDebounceSeconds: 0.01, burstDebounceSeconds: 0.01),
            startLiveWatcher: false, stepSeconds: 0)
        await second.setScanPriority(.high)
        await second.enableVolume(rootPath: fixture.path)
        let finished = try await eventually { await second.stats(forRoot: fixture.path)?.totalFiles == 60 }
        XCTAssertTrue(finished)
        await second.disableVolume(rootPath: fixture.path)
    }

    func testCheckCountsHardLinksOnce() throws {
        let fixture = try makeFixture(directories: 2)
        try FileManager.default.linkItem(at: fixture.root.appendingPathComponent("d0/first"),
                                         to: fixture.root.appendingPathComponent("d1/linked"))
        var index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: fixture.path))
        let before = index.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: false)
        XCTAssertEqual(before.totalFiles, 2)
        index.pendingWork.lastFullCheck = 0
        XCTAssertNil(index.beginCheckIfDue())
        index.continueCheck(ledger: .init()) { false }
        let after = index.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: false)
        XCTAssertEqual(after.totalFiles, before.totalFiles)
        XCTAssertEqual(after.totalBytes, before.totalBytes)
    }

    func testChecksDoNotRunBackToBack() throws {
        let fixture = try makeFixture()
        var index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: fixture.path))
        index.noteLostEvents()
        let now = index.pendingWork.lastFullCheck
        XCTAssertEqual(index.beginCheckIfDue(now: now + 60), 7_140)
        XCTAssertTrue(index.pendingWork.owesCheck)
        XCTAssertNotNil(index.beginCheckIfDue(now: now))
        XCTAssertNil(index.beginCheckIfDue(now: now - 90_000), "A clock set backwards must not block the check")
        XCTAssertTrue(index.pendingWork.isChecking)
    }

    func testCoolingFoldersSurviveARestart() async throws {
        let fixture = try makeFixture()
        var index = try saveIndex(fixture)
        index.pendingWork.directories = [fixture.path + "/d2"]
        try index.save(to: fixture.snapshot)
        XCTAssertEqual(VolumeDiskIndex.load(from: fixture.snapshot)?.pendingWork, index.pendingWork)
        try Data([1]).write(to: fixture.root.appendingPathComponent("d2/late"))
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage, startLiveWatcher: false)
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        let found = try await eventually { await coordinator.stats(forRoot: fixture.path)?.totalFiles == 4 }
        XCTAssertTrue(found)
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testRestartedEventNumberingTriggersACheck() async throws {
        let fixture = try makeFixture()
        var index = try saveIndex(fixture)
        index.lastEventId = UInt64.max / 4
        index.pendingWork.lastFullCheck = 0
        try index.save(to: fixture.snapshot)
        try Data([1]).write(to: fixture.root.appendingPathComponent("d0/late"))
        let coordinator = DiskIndexCoordinator(baseDirectory: fixture.storage, startLiveWatcher: false)
        // Background work can be starved on a busy test machine.
        await coordinator.setScanPriority(.high)
        await coordinator.enableVolume(rootPath: fixture.path)
        let found = try await eventually { await coordinator.stats(forRoot: fixture.path)?.totalFiles == 4 }
        XCTAssertTrue(found)
        let marker = await coordinator.stats(forRoot: fixture.path)?.lastEventId
        XCTAssertLessThanOrEqual(marker ?? .max, VolumeDiskIndex.currentEventId())
        await coordinator.disableVolume(rootPath: fixture.path)
    }

    func testIndexFromThePreviousVersionStillLoads() throws {
        let fixture = try makeFixture()
        let index = try saveIndex(fixture)
        // Version 2 ended before the pending-work section.
        var bytes = [UInt8](try Data(contentsOf: fixture.snapshot).dropLast(8 + 4 + 4 + 4 + 4 + 1 + 8))
        bytes.replaceSubrange(8..<12, with: [2, 0, 0, 0])
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        withUnsafeBytes(of: hash.littleEndian) { bytes.append(contentsOf: $0) }
        try Data(bytes).write(to: fixture.snapshot)
        let loaded = try XCTUnwrap(VolumeDiskIndex.load(from: fixture.snapshot))
        XCTAssertEqual(loaded.lastEventId, index.lastEventId)
        XCTAssertEqual(loaded.pendingWork, PendingIndexWork())
    }

    /// Events can still be arriving while a watcher is stopped and freed.
    func testStoppingAWatcherWhileEventsArriveIsSafe() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for round in 0..<400 {
            let received = ReceivedPaths()
            let watchers = (0..<8).map { _ in
                FSEventsWatcher(rootPath: root.path, sinceWhen: 0, latencySeconds: 0) { received.add($0.paths) }
            }
            try Data([1]).write(to: root.appendingPathComponent("file-\(round % 8)"))
            usleep(UInt32(round % 40) * 50)
            watchers.forEach { $0.stop() }
        }
    }

    private final class ReceivedPaths: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        func add(_ new: [String]) { lock.withLock { paths += new } }
    }
}
