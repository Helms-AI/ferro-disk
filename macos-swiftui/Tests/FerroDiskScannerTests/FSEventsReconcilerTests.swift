import CoreServices
@testable import FerroDiskScanner
import Foundation
import XCTest

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: CFAbsoluteTime

    init(_ start: CFAbsoluteTime) {
        self.current = start
    }

    var now: CFAbsoluteTime {
        lock.withLock { current }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current += seconds }
    }

    func set(_ timestamp: CFAbsoluteTime) {
        lock.withLock { current = timestamp }
    }
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { cont in
            lock.lock()
            if opened {
                lock.unlock()
                cont.resume()
            } else {
                continuations.append(cont)
                lock.unlock()
            }
        }
    }

    func open() {
        lock.lock()
        opened = true
        let waiting = continuations
        continuations.removeAll()
        lock.unlock()
        for cont in waiting {
            cont.resume()
        }
    }
}

private actor RecordedPlans {
    private var plans: [AdaptiveBurstCoalescer.FlushPlan] = []

    func append(_ plan: AdaptiveBurstCoalescer.FlushPlan) {
        plans.append(plan)
    }

    func waitForCount(_ count: Int, timeoutSeconds: TimeInterval = 3.0) async -> [AdaptiveBurstCoalescer.FlushPlan]? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if plans.count >= count {
                return plans
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return plans.count >= count ? plans : nil
    }
}

private actor RecordedBatches {
    private var batches: [FSEventsBatch] = []

    func append(_ incoming: [FSEventsBatch]) {
        batches.append(contentsOf: incoming)
    }

    func all() -> [FSEventsBatch] {
        batches
    }
}

final class FSEventsReconcilerTests: XCTestCase {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func testVolumeBurstCountsReconcileTargetsAndKeepsTemporaryChurnOutOfLiveScans() {
        var queue = AdaptiveBurstCoalescer(maxDirtyPaths: 4, canonicalizePath: { $0 })
        let paths = ["/private/var/folders/ab/user/X/random/one", "/var/folders/zz/other/T/build",
                     "/tmp/job", "/private/tmp/tool", "/var/tmp/new", "/private/var/tmp/new",
                     "/work/tree/a", "/work/tree/b", "/work/tree/c", "/work/tree/d",
                     "/private/tmp-backup", "/private/var/folders/ab/user/0/data"]
        var flags = Array(repeating: UInt32(0), count: paths.count)
        flags[0] = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
        flags[7] = UInt32(kFSEventStreamEventFlagMustScanSubDirs)
        queue.ingest(FSEventsBatch(paths: paths, flags: flags, eventIds: paths.indices.map { UInt64($0 + 1) }),
                     now: 1, volumeRoot: "/", recursiveTarget: { $0.hasPrefix("/work/tree/") ? "/work/tree" : nil })
        let plan = queue.drain()
        XCTAssertFalse(plan.needsFullRescan)
        XCTAssertEqual(plan.dirtySubtrees, ["/work/tree"])
        XCTAssertEqual(plan.dirtyDirs, ["/private/tmp-backup", "/private/var/folders/ab/user/0/data"])
        XCTAssertEqual(plan.maxEventId, UInt64(paths.count))
    }

    func testVolumeTemporaryPolicyPreservesExplicitRootsAndStreamRecovery() {
        var queue = AdaptiveBurstCoalescer(canonicalizePath: { $0 })
        let event = FSEventsBatch(paths: ["/tmp/work"], flags: [0], eventIds: [1])
        queue.ingest(event, now: 1, volumeRoot: "/tmp", recursiveTarget: { _ in nil })
        XCTAssertEqual(queue.drain().dirtyDirs, ["/tmp/work"])
        queue.ingest(event, now: 2, volumeRoot: "/", recursiveTarget: { _ in nil })
        XCTAssertFalse(queue.hasPendingWork)
        queue.ingest(FSEventsBatch(paths: ["/tmp", "/tmp"], flags: [
            UInt32(kFSEventStreamEventFlagKernelDropped), UInt32(kFSEventStreamEventFlagHistoryDone)
        ], eventIds: [2, 3]), now: 3, volumeRoot: "/", recursiveTarget: { _ in nil })
        let plan = queue.drain()
        XCTAssertTrue(plan.needsFullRescan)
        XCTAssertTrue(plan.sawHistoryDone)
        XCTAssertEqual(plan.maxEventId, 3)
    }

    func testScanPriorityDefaultsToLowAndHonorsWorkerCeilings() throws {
        let suite = "scan-priority-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ScanPriority.load(from: defaults), .low)
        defaults.set("high", forKey: "ferro.scanPriority")
        XCTAssertEqual(ScanPriority.load(from: defaults), .high)
        defaults.set("unknown", forKey: "ferro.scanPriority")
        XCTAssertEqual(ScanPriority.load(from: defaults), .low)
        XCTAssertEqual(ScanPriority.low.workerCount(limit: 12), 1)
        XCTAssertEqual(ScanPriority.high.workerCount(limit: 8), 8)
        XCTAssertEqual(VolumeDiskIndex.recommendedWorkerCount(requested: 1), 1)
        XCTAssertLessThanOrEqual(VolumeDiskIndex.recommendedWorkerCount(requested: 2), 2)
    }

    func testRepairPacerYieldsAndHonorsActiveBackoff() {
        let pacer = RepairPacer(priority: .low)
        let clock = ProcessInfo.processInfo
        pacer.waitIfNeeded(cancelled: { false })
        let busyUntil = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) + 9_000_000
        while clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) < busyUntil {}
        let start = clock.systemUptime
        pacer.waitIfNeeded(cancelled: { false })
        XCTAssertGreaterThanOrEqual(clock.systemUptime - start, 0.010)
        let resume = clock.systemUptime + 0.050
        pacer.pause(until: resume)
        pacer.waitIfNeeded(cancelled: { false })
        XCTAssertGreaterThanOrEqual(clock.systemUptime, resume)
    }

    func testRepairDoesNotChargeTimeWaitingOnDiskAsCPU() {
        let pacer = RepairPacer(priority: .low)
        pacer.waitIfNeeded(cancelled: { false })
        Thread.sleep(forTimeInterval: 0.030)
        let start = ProcessInfo.processInfo.systemUptime
        pacer.waitIfNeeded(cancelled: { false })
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.05)
    }

    func testMacVolumeExclusionsAreAnchoredToTheVolumeRoot() {
        let paths = ["/.Spotlight-V100/db", "/.fseventsd/log", "/.DocumentRevisions-V100/data",
                     "/.TemporaryItems/session", "/private/var/vm/swap", "/private/var/run/service",
                     "/System/Volumes/Data/Users", "/Volumes/Backup/Library", "/dev/fd",
                     "/Users/me/Library/Caches/app", "/Users/me/project/.TemporaryItems", "/tmp-old"]
        var queue = AdaptiveBurstCoalescer(canonicalizePath: { $0 })
        queue.ingest(FSEventsBatch(paths: paths, flags: Array(repeating: 0, count: paths.count),
                                   eventIds: paths.indices.map { UInt64($0 + 1) }),
                     now: 1, volumeRoot: "/", recursiveTarget: { _ in nil })
        XCTAssertEqual(queue.drain().dirtyDirs, paths.suffix(3).sorted())
        queue.ingest(FSEventsBatch(paths: ["/Volumes/External/.fseventsd/db", "/Volumes/External/photo"],
                                   flags: [0, 0], eventIds: [22, 23]), now: 2,
                     volumeRoot: "/Volumes/External", recursiveTarget: { _ in nil })
        XCTAssertEqual(queue.drain().dirtyDirs, ["/Volumes/External/photo"])
    }

    func testRepairSkipsSystemScratchDirectoriesOnlyOnBootVolume() {
        let path = "/private/var/folders/xy/account/X/vendor"
        var config = VolumeIndexConfig.default
        XCTAssertFalse(config.excludesTemporaryDirectory(path, root: "/"))
        config.repairPriority = .low
        XCTAssertTrue(config.excludesTemporaryDirectory(path, root: "/"))
        XCTAssertTrue(config.excludesTemporaryDirectory("/private/tmp", root: "/"))
        XCTAssertFalse(config.excludesTemporaryDirectory(path, root: "/private/var"))
        XCTAssertFalse(config.excludesTemporaryDirectory("/Users/me/tmp", root: "/"))
    }

    func testAutomaticRepairUsesLowPriorityAndCollectsEventsDuringScan() async throws {
        let root = try makeTempDir("automatic-repair")
        let storage = try makeTempDir("repair-storage")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        let started = AsyncGate()
        let finish = AsyncGate()
        let builds = AtomicCounter()
        let coordinator = DiskIndexCoordinator(baseDirectory: storage, startLiveWatcher: false,
            fullBuildExecutor: { path, cfg, workers, cancelled, _ in
                var built = VolumeDiskIndex.buildFull(rootPath: path, config: cfg, maxConcurrency: workers,
                                                      isCancelled: cancelled)
                if builds.increment() == 1 {
                    _ = built?.reconcileSubtree(atPath: path)
                } else {
                    XCTAssertEqual(workers, 1)
                    XCTAssertEqual(cfg.repairPriority, .low)
                    started.open()
                    await finish.wait()
                }
                return built
            })
        await coordinator.enableVolume(rootPath: path)
        for _ in 0..<100 {
            if await coordinator.isReady(forPath: path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let loss = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagMustScanSubDirs)
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [loss], eventIds: [1]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        await started.wait()
        try Data([1]).write(to: root.appendingPathComponent("late"))
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [0], eventIds: [2]), forRoot: path)
        let queued = await coordinator.slotDiagnostics(forRoot: path)
        XCTAssertEqual(queued?.pendingDirtyPathCount, 1)
        finish.open()
        for _ in 0..<100 {
            if await coordinator.backgroundWork() == .idle { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        await coordinator.flushPendingEvents(forRoot: path)
        let after = await coordinator.stats(forRoot: path)
        XCTAssertEqual(after?.totalFiles, 1)
        await coordinator.disableVolume(rootPath: path)
    }

    func testRepairReplaysLostEventsOnceBeforeSchedulingAnotherBuild() async throws {
        let root = try makeTempDir("repair-replay")
        let storage = try makeTempDir("repair-replay-storage")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        var index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: path))
        _ = index.reconcileSubtree(atPath: path)
        let file = VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: storage)
        try index.save(to: file)
        let coordinator = DiskIndexCoordinator(baseDirectory: storage, startLiveWatcher: false)
        await coordinator.enableVolume(rootPath: path)
        let loss = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagMustScanSubDirs)
        let gap = FSEventsBatch(paths: [path], flags: [loss], eventIds: [index.lastEventId + 1])
        await coordinator.ingestBatch(gap, forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        for _ in 0..<100 {
            if await coordinator.backgroundWork() == .idle { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try Data([1]).write(to: root.appendingPathComponent("late"))
        await coordinator.ingestBatch(gap, forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        let replay = await coordinator.stats(forRoot: path)
        XCTAssertEqual(replay?.isCatchingUp, true)
        let done = UInt32(kFSEventStreamEventFlagHistoryDone)
        let since = try XCTUnwrap(replay?.lastEventId)
        await coordinator.ingestBatch(FSEventsBatch(paths: [path, path], flags: [0, done],
            eventIds: [since + 1, since + 2]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        XCTAssertEqual(VolumeDiskIndex.load(from: file)?.stats().totalFiles, 1)
        await coordinator.ingestBatch(gap, forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        let retry = await coordinator.slotDiagnostics(forRoot: path)
        XCTAssertEqual(retry?.isFullRescanPending, true)
        await coordinator.disableVolume(rootPath: path)
    }

    func testSiblingSubtreesDrainWithinDebounceWindow() {
        let count = 4_000
        var queue = AdaptiveBurstCoalescer(canonicalizePath: { $0 })
        let roots = (0..<count).map { "/projects/checkout-\($0)" }
        let paths = roots + roots.map { $0 + "/nested" } + ["/projects/checkout-00"]
        queue.ingest(FSEventsBatch(paths: paths,
            flags: Array(repeating: UInt32(kFSEventStreamEventFlagMustScanSubDirs), count: paths.count),
            eventIds: paths.indices.map { UInt64($0) }))
        let start = CFAbsoluteTimeGetCurrent()
        let plan = queue.drain()
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, queue.normalDebounceSeconds)
        XCTAssertEqual(Set(plan.dirtySubtrees), Set(roots + ["/projects/checkout-00"]))
    }

    func testLargeRolledTreeChecksCancellationDuringTraversal() throws {
        let root = try makeTempDir("cancel-tree")
        defer { try? FileManager.default.removeItem(at: root) }
        for i in 0..<128 {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("node_modules/d-\(i)"),
                                                    withIntermediateDirectories: true)
        }
        let checks = AtomicCounter()
        let index = VolumeDiskIndex.buildFull(rootPath: root.path, config: .default, maxConcurrency: 1,
                                              isCancelled: { checks.increment() >= 5 })
        XCTAssertTrue(index == nil)
    }

    func testFailedCheckpointsRemainPendingUntilStorageRecovers() async throws {
        let root = try makeTempDir("retry")
        let storage = try makeTempDir("retry-storage")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        let blocked = storage.appendingPathComponent("index")
        try Data().write(to: blocked)
        let coordinator = DiskIndexCoordinator(baseDirectory: blocked, startLiveWatcher: false)
        await coordinator.enableVolume(rootPath: path)
        for _ in 0..<100 {
            if await coordinator.isReady(forPath: path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let snapshot = VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: blocked)
        try FileManager.default.removeItem(at: blocked)
        await coordinator.flushCheckpoints()
        XCTAssertNotNil(VolumeDiskIndex.load(from: snapshot))

        if FileManager.default.fileExists(atPath: blocked.path) {
            try FileManager.default.removeItem(at: blocked)
        }
        try Data().write(to: blocked)
        let before = await coordinator.stats(forRoot: path)
        let next = try XCTUnwrap(before?.lastEventId) + 1
        let done = UInt32(kFSEventStreamEventFlagHistoryDone)
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [done], eventIds: [next]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        await coordinator.flushCheckpoints()
        try FileManager.default.removeItem(at: blocked)
        await coordinator.flushCheckpoints()
        XCTAssertEqual(VolumeDiskIndex.load(from: snapshot)?.lastEventId, next)
        await coordinator.disableVolume(rootPath: path)
    }

    func testDisableCancelsOutstandingReconciliation() async throws {
        let root = try makeTempDir("cancel-reconcile")
        let storage = try makeTempDir("cancel-reconcile-storage")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
        let entered = AsyncGate()
        let resume = AsyncGate()
        let cancelled = AtomicCounter()
        let coordinator = DiskIndexCoordinator(baseDirectory: storage, startLiveWatcher: false,
            reconcileExecutor: { index, _, _, _, _, _ in
                entered.open()
                await resume.wait()
                if Task.isCancelled { cancelled.increment() }
                return DiskIndexCoordinator.ReconcileOutcome(updated: index, didChange: false, nextDirty: false,
                                                              didCheckpoint: false, sawHistoryDone: false)
            })
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        await coordinator.enableVolume(rootPath: path)
        for _ in 0..<100 {
            if await coordinator.isReady(forPath: path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [0], eventIds: [10]), forRoot: path)
        let flush = Task { await coordinator.flushPendingEvents(forRoot: path) }
        await entered.wait()
        await coordinator.disableVolume(rootPath: path)
        resume.open()
        await flush.value
        for _ in 0..<50 {
            if cancelled.current > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(cancelled.current, 1)
    }

    func testDisabledVolumeCannotBeResurrectedByLateBuild() async throws {
        let root = try makeTempDir("cancel-build")
        let snapshots = try makeTempDir("cancel-build-snapshots")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapshots)
        }
        let entered = AsyncGate()
        let resume = AsyncGate()
        let returned = AsyncGate()
        let cancelled = AtomicCounter()
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        let coordinator = DiskIndexCoordinator(baseDirectory: snapshots, startLiveWatcher: false,
            fullBuildExecutor: { root, config, _, isCancelled, _ in
                let index = VolumeDiskIndex.buildFull(rootPath: root, config: config, maxConcurrency: 1)
                entered.open()
                await resume.wait()
                if isCancelled() { cancelled.increment() }
                returned.open()
                return index
            })
        await coordinator.enableVolume(rootPath: path)
        await entered.wait()
        await coordinator.disableVolume(rootPath: path)
        resume.open()
        await returned.wait()
        try await Task.sleep(for: .milliseconds(100))
        let enabled = await coordinator.enabledVolumes()
        XCTAssertEqual(cancelled.current, 1)
        XCTAssertTrue(enabled.isEmpty)
        let snapshot = VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: snapshots)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.path))
    }

    func testRestoredIndexKeepsBackgroundExclusionsWhenRefreshingParents() async throws {
        let root = try makeTempDir("restored-parent")
        let storage = try makeTempDir("restored-index")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        let index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: path, maxConcurrency: 1))
        let file = VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: storage)
        try index.save(to: file)
        let executions = AtomicCounter()
        let coordinator = DiskIndexCoordinator(baseDirectory: storage, startLiveWatcher: false,
            reconcileExecutor: { snapshot, _, _, _, _, _ in
                executions.increment()
                let scratch = "/private/var/folders/xy/account/X"
                XCTAssertTrue(snapshot.config.excludesTemporaryDirectory(scratch, root: "/"))
                XCTAssertFalse(snapshot.config.excludesTemporaryDirectory(scratch, root: path))
                XCTAssertEqual(snapshot.config.repairPriority, .low)
                return DiskIndexCoordinator.ReconcileOutcome(updated: snapshot, didChange: false,
                    nextDirty: false, didCheckpoint: false, sawHistoryDone: false)
            })
        await coordinator.enableVolume(rootPath: path)
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [0],
            eventIds: [index.lastEventId + 1]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        XCTAssertEqual(executions.current, 1)
        await coordinator.disableVolume(rootPath: path)
    }

    func testNewTreeBurstReconcilesAtFirstMissingDirectory() throws {
        let root = try makeTempDir("new-tree")
        defer { try? FileManager.default.removeItem(at: root) }
        let index = try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: root.path, config: .default, maxConcurrency: 1))
        let newTree = index.rootPath + "/new"
        try FileManager.default.createDirectory(atPath: newTree, withIntermediateDirectories: false)
        var queue = AdaptiveBurstCoalescer(maxDirtyPaths: 3, canonicalizePath: { $0 })
        queue.ingest(FSEventsBatch(paths: (1...8).map { newTree + "/dir-\($0)" },
                                   flags: Array(repeating: 0, count: 8), eventIds: Array(1...8)),
                     now: 1, volumeRoot: index.rootPath, recursiveTarget: index.recursiveTarget(forCanonicalPath:))
        let plan = queue.drain()
        XCTAssertFalse(plan.needsFullRescan)
        XCTAssertEqual(plan.dirtySubtrees, [newTree])
    }

    // MARK: - AdaptiveBurstCoalescer Tests

    func testAdaptiveBurstCoalescerCapsDirtyPathsAtDefaultLimitAndClearsBuffers() {
        var coalescer = AdaptiveBurstCoalescer()
        XCTAssertEqual(coalescer.maxDirtyPaths, 10_000)
        let baseTime: CFAbsoluteTime = 1_000.0

        // Ingest 205 batches x 50 unique paths = 10,250 unique paths (> 10,000 default cap).
        var nextEventId: UInt64 = 1
        for batchIndex in 0..<205 {
            var paths: [String] = []
            var flags: [UInt32] = []
            var eventIds: [UInt64] = []
            paths.reserveCapacity(50)
            flags.reserveCapacity(50)
            eventIds.reserveCapacity(50)

            for itemIndex in 0..<50 {
                paths.append("/tmp/ferrodisk-burst-test/b\(batchIndex)/d\(itemIndex)")
                flags.append(0)
                eventIds.append(nextEventId)
                nextEventId += 1
            }
            coalescer.ingest(
                FSEventsBatch(paths: paths, flags: flags, eventIds: eventIds),
                now: baseTime
            )
        }

        // Send one trailing HistoryDone event with a higher eventId after escalation.
        coalescer.ingest(
            FSEventsBatch(
                paths: ["/"],
                flags: [UInt32(kFSEventStreamEventFlagHistoryDone)],
                eventIds: [nextEventId + 42]
            ),
            now: baseTime
        )

        XCTAssertTrue(coalescer.isFullRescanPending)
        XCTAssertEqual(coalescer.pendingDirtyPathCount, 0)
        XCTAssertEqual(coalescer.latestEventId, nextEventId + 42)

        let plan = coalescer.drain()
        XCTAssertTrue(plan.needsFullRescan, "Exceeding default maxDirtyPaths (10_000) must escalate to full rescan")
        XCTAssertTrue(plan.dirtyDirs.isEmpty, "Escalation to full rescan must clear dirtyDirs")
        XCTAssertTrue(plan.dirtySubtrees.isEmpty, "Escalation to full rescan must clear dirtySubtrees")
        XCTAssertEqual(plan.maxEventId, nextEventId + 42, "maxEventId must continue advancing after full-rescan escalation")
        XCTAssertTrue(plan.sawHistoryDone, "HistoryDone must still be recorded after full-rescan escalation")
        XCTAssertFalse(coalescer.hasPendingWork)
    }

    func testAdaptiveBurstCoalescerCustomCapSkipsCanonicalizeOnceFullRescanSet() {
        let canonicalizeCounter = AtomicCounter()
        var coalescer = AdaptiveBurstCoalescer(
            normalDebounceSeconds: 0.75,
            burstDebounceSeconds: 3.0,
            burstThresholdPerTwoSeconds: 200,
            maxDirtyPaths: 120,
            canonicalizePath: { path in
                canonicalizeCounter.increment()
                return path
            }
        )

        // Ingest 119 unique paths -> stays incremental (below 120 cap).
        let firstPaths = (0..<119).map { "/tmp/ferrodisk-cap/p\($0)" }
        coalescer.ingest(
            FSEventsBatch(
                paths: firstPaths,
                flags: Array(repeating: 0, count: 119),
                eventIds: (1...119).map(UInt64.init)
            ),
            now: 500.0
        )
        XCTAssertFalse(coalescer.isFullRescanPending)
        XCTAssertEqual(coalescer.pendingDirtyPathCount, 119)
        XCTAssertEqual(canonicalizeCounter.current, 119)

        // Next batch of 50 paths hits 120 on the very first path; remaining 49 must skip canonicalizePath.
        let overflowPaths = (119..<169).map { "/tmp/ferrodisk-cap/p\($0)" }
        coalescer.ingest(
            FSEventsBatch(
                paths: overflowPaths,
                flags: Array(repeating: 0, count: 50),
                eventIds: (120...169).map(UInt64.init)
            ),
            now: 500.1
        )
        XCTAssertTrue(coalescer.isFullRescanPending)
        XCTAssertEqual(coalescer.pendingDirtyPathCount, 0)
        XCTAssertEqual(canonicalizeCounter.current, 120, "canonicalizePath must be skipped for remaining items once needsFullRescan is set")
        XCTAssertEqual(coalescer.latestEventId, 169)

        // Subsequent batches while needsFullRescan == true must do 0 canonicalizePath calls yet still advance maxEventId & sawHistoryDone.
        for batchIdx in 0..<10 {
            let baseId = UInt64(1_000 + batchIdx * 50)
            let paths = (0..<50).map { "/tmp/ferrodisk-cap/after/\(batchIdx)/\($0)" }
            var flags = Array(repeating: UInt32(0), count: 50)
            if batchIdx == 9 {
                flags[49] = UInt32(kFSEventStreamEventFlagHistoryDone)
            }
            let ids = (0..<50).map { baseId + UInt64($0) }
            coalescer.ingest(FSEventsBatch(paths: paths, flags: flags, eventIds: ids), now: 500.2)
        }

        XCTAssertEqual(canonicalizeCounter.current, 120, "canonicalizePath must never run once needsFullRescan is already true")
        let plan = coalescer.drain()
        XCTAssertTrue(plan.needsFullRescan)
        XCTAssertTrue(plan.dirtyDirs.isEmpty)
        XCTAssertTrue(plan.dirtySubtrees.isEmpty)
        XCTAssertEqual(plan.maxEventId, 1_499)
        XCTAssertTrue(plan.sawHistoryDone)
    }

    func testKernelDroppedFlagClearsBufferedDirtyPathsImmediatelyAndSkipsCanonicalize() {
        let canonicalizeCounter = AtomicCounter()
        var coalescer = AdaptiveBurstCoalescer(
            canonicalizePath: { path in
                canonicalizeCounter.increment()
                return path
            }
        )
        coalescer.ingest(
            FSEventsBatch(
                paths: ["/tmp/ferrodisk-a", "/tmp/ferrodisk-b"],
                flags: [0, UInt32(kFSEventStreamEventFlagMustScanSubDirs)],
                eventIds: [10, 11]
            ),
            now: 100.0
        )
        XCTAssertEqual(canonicalizeCounter.current, 2)

        coalescer.ingest(
            FSEventsBatch(
                paths: ["/"],
                flags: [UInt32(kFSEventStreamEventFlagKernelDropped)],
                eventIds: [12]
            ),
            now: 100.1
        )
        XCTAssertTrue(coalescer.isFullRescanPending)
        XCTAssertEqual(coalescer.pendingDirtyPathCount, 0)
        XCTAssertEqual(canonicalizeCounter.current, 2)

        coalescer.ingest(
            FSEventsBatch(
                paths: ["/tmp/ferrodisk-c"],
                flags: [0],
                eventIds: [13]
            ),
            now: 100.2
        )
        XCTAssertEqual(canonicalizeCounter.current, 2)

        let plan = coalescer.drain()
        XCTAssertTrue(plan.needsFullRescan)
        XCTAssertTrue(plan.dirtyDirs.isEmpty)
        XCTAssertTrue(plan.dirtySubtrees.isEmpty)
        XCTAssertEqual(plan.maxEventId, 13)
    }

    // MARK: - DiskIndexCoordinator Deadlock & Zero-CoW Regression Tests

    func testProcessFlushWhileReconcilingClearsFlushTaskAndDrainsPendingEvents() async throws {
        let root = try makeTempDir("ferro-reconcile-deadlock")
        let snapDir = try makeTempDir("ferro-reconcile-deadlock-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let dirA = root.appendingPathComponent("dirA", isDirectory: true)
        let dirB = root.appendingPathComponent("dirB", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let canonicalDirA = VolumeDiskIndex.canonicalizePath(dirA.path)
        let canonicalDirB = VolumeDiskIndex.canonicalizePath(dirB.path)

        let firstReconcileEntered = AsyncGate()
        let releaseFirstReconcile = AsyncGate()
        let reconcileCount = AtomicCounter()
        let recordedPlans = RecordedPlans()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            startLiveWatcher: false,
            reconcileExecutor: { snapshot, plan, _, wasDirty, _, _ in
                let call = reconcileCount.increment()
                await recordedPlans.append(plan)
                if call == 1 {
                    firstReconcileEntered.open()
                    await releaseFirstReconcile.wait()
                }
                var updated = snapshot
                if plan.maxEventId > updated.lastEventId {
                    updated.lastEventId = plan.maxEventId
                }
                return DiskIndexCoordinator.ReconcileOutcome(
                    updated: updated,
                    didChange: false,
                    nextDirty: wasDirty,
                    didCheckpoint: false,
                    sawHistoryDone: plan.sawHistoryDone
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        var ready = false
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) {
                ready = true
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(ready, "Expected initial build to complete")

        // Batch 1 starts Reconcile #1, which pauses on `releaseFirstReconcile`.
        let baseEventId = (await coord.stats(forRoot: canonicalRoot)?.lastEventId ?? 0) + 10
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalDirA], flags: [0], eventIds: [baseEventId]),
            forRoot: canonicalRoot
        )
        await firstReconcileEntered.wait()

        // While `isReconciling == true`, ingest Batch 2 and explicitly force a scheduled flush collision.
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalDirB], flags: [0], eventIds: [baseEventId + 1]),
            forRoot: canonicalRoot
        )
        await coord.scheduleStaleFlushTaskForTesting(forRoot: canonicalRoot)
        let diagBeforeProcessFlush = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagBeforeProcessFlush?.isReconciling, true)
        XCTAssertEqual(diagBeforeProcessFlush?.hasFlushTask, true)

        // Calling processFlush while isReconciling == true MUST clear flushTask rather than leaving it wedged!
        await coord.processFlush(
            forRoot: canonicalRoot,
            forceCheckpoint: false,
            scheduledGeneration: diagBeforeProcessFlush?.flushGeneration
        )
        let diagAfterProcessFlush = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagAfterProcessFlush?.isReconciling, true)
        XCTAssertEqual(
            diagAfterProcessFlush?.hasFlushTask,
            false,
            "processFlush returning early on isReconciling MUST clear slot.flushTask to avoid permanent deadlock"
        )
        XCTAssertEqual(diagAfterProcessFlush?.pendingDirtyPathCount, 1)

        // Release Reconcile #1 -> finishFlush MUST immediately schedule Reconcile #2 and drain dirB!
        releaseFirstReconcile.open()
        let plans = await recordedPlans.waitForCount(2, timeoutSeconds: 3.0)
        XCTAssertNotNil(plans, "finishFlush must drain pending events after Reconcile #1 finishes (deadlock regression)")
        XCTAssertEqual(plans?.count, 2)
        XCTAssertEqual(plans?.first?.dirtyDirs, [canonicalDirA])
        XCTAssertEqual(plans?.last?.dirtyDirs, [canonicalDirB])

        // Wait briefly for Reconcile #2's finishFlush to complete and verify zero lingering dirty paths.
        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false && diag?.pendingDirtyPathCount == 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        let finalDiag = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(finalDiag?.pendingDirtyPathCount, 0)
        XCTAssertEqual(finalDiag?.isReconciling, false)
        let finalLastEventId = await coord.stats(forRoot: canonicalRoot)?.lastEventId
        XCTAssertEqual(finalLastEventId, baseEventId + 1)
        await coord.disableVolume(rootPath: root.path)
    }

    func testIngestDuringReconcileNaturallyDrainsPendingEventsWithoutDeadlock() async throws {
        let root = try makeTempDir("ferro-reconcile-natural")
        let snapDir = try makeTempDir("ferro-reconcile-natural-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let dirA = root.appendingPathComponent("dirA", isDirectory: true)
        let dirB = root.appendingPathComponent("dirB", isDirectory: true)
        let dirC = root.appendingPathComponent("dirC", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirC, withIntermediateDirectories: true)
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let canonicalDirA = VolumeDiskIndex.canonicalizePath(dirA.path)
        let canonicalDirB = VolumeDiskIndex.canonicalizePath(dirB.path)
        let canonicalDirC = VolumeDiskIndex.canonicalizePath(dirC.path)

        let firstReconcileEntered = AsyncGate()
        let releaseFirstReconcile = AsyncGate()
        let reconcileCount = AtomicCounter()
        let recordedPlans = RecordedPlans()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            startLiveWatcher: false,
            reconcileExecutor: { snapshot, plan, _, wasDirty, _, _ in
                let call = reconcileCount.increment()
                await recordedPlans.append(plan)
                if call == 1 {
                    firstReconcileEntered.open()
                    await releaseFirstReconcile.wait()
                }
                var updated = snapshot
                if plan.maxEventId > updated.lastEventId {
                    updated.lastEventId = plan.maxEventId
                }
                return DiskIndexCoordinator.ReconcileOutcome(
                    updated: updated,
                    didChange: false,
                    nextDirty: wasDirty,
                    didCheckpoint: false,
                    sawHistoryDone: plan.sawHistoryDone
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let isReady = await coord.isReady(forPath: root.path)
        XCTAssertTrue(isReady)

        let baseEventId = (await coord.stats(forRoot: canonicalRoot)?.lastEventId ?? 0) + 10
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalDirA], flags: [0], eventIds: [baseEventId]),
            forRoot: canonicalRoot
        )
        await firstReconcileEntered.wait()

        // Multiple batches arrive naturally while Reconcile #1 is in flight.
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalDirB], flags: [0], eventIds: [baseEventId + 1]),
            forRoot: canonicalRoot
        )
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalDirC], flags: [0], eventIds: [baseEventId + 2]),
            forRoot: canonicalRoot
        )
        // Allow longer than debounce while still reconciling; no stuck flushTask should form.
        try await Task.sleep(for: .milliseconds(60))
        releaseFirstReconcile.open()

        let plans = await recordedPlans.waitForCount(2, timeoutSeconds: 3.0)
        XCTAssertNotNil(plans)
        XCTAssertEqual(plans?.count, 2)
        XCTAssertEqual(plans?.last?.dirtyDirs, [canonicalDirB, canonicalDirC].sorted())
        await coord.disableVolume(rootPath: root.path)
    }

    func testCoordinatorFastBurstIngestionAvoidsCoWThrashAndCollapsesAtCap() async throws {
        let root = try makeTempDir("ferro-burst-cow")
        let snapDir = try makeTempDir("ferro-burst-cow-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 30.0,
                burstDebounceSeconds: 30.0,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            startLiveWatcher: false
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let ready = await coord.isReady(forPath: root.path)
        XCTAssertTrue(ready)

        // Pre-build 200 batches x 50 paths = 10,000 unique paths.
        // The first 199 batches (9,950 paths) stay below the cap so any struct CoW on VolumeSlot
        // would copy a multi-thousand-entry Set<String> on every single ingestBatch call.
        var batches: [FSEventsBatch] = []
        batches.reserveCapacity(200)
        var evId: UInt64 = 100
        for batchIdx in 0..<200 {
            var paths: [String] = []
            var flags: [UInt32] = []
            var ids: [UInt64] = []
            paths.reserveCapacity(50)
            flags.reserveCapacity(50)
            ids.reserveCapacity(50)
            for itemIdx in 0..<50 {
                paths.append("\(canonicalRoot)/burst-\(batchIdx)/item-\(itemIdx)")
                flags.append(0)
                ids.append(evId)
                evId += 1
            }
            batches.append(FSEventsBatch(paths: paths, flags: flags, eventIds: ids))
        }

        let start = CFAbsoluteTimeGetCurrent()
        for idx in 0..<199 {
            await coord.ingestBatch(batches[idx], forRoot: canonicalRoot)
        }
        let diagBeforeCap = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagBeforeCap?.pendingDirtyPathCount, 9_950)
        XCTAssertEqual(diagBeforeCap?.isFullRescanPending, false)

        // Batch 200 crosses 10_000 -> collapses to needsFullRescan = true and clears dirty sets.
        await coord.ingestBatch(batches[199], forRoot: canonicalRoot)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        let diagAfterCap = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagAfterCap?.isFullRescanPending, true)
        XCTAssertEqual(diagAfterCap?.pendingDirtyPathCount, 0)
        XCTAssertEqual(diagAfterCap?.latestEventId, evId - 1)
        XCTAssertLessThan(
            elapsed,
            2.0,
            "Ingesting 200 x 50 paths without CoW thrash must stay fast (took \(elapsed)s)"
        )

        await coord.disableVolume(rootPath: root.path)
    }

    // MARK: - FSEventsBatchRelay Single-Task Coalescing Tests

    func testBatchRelayCoalescesBurstIntoSingleInFlightDrainTaskInFifoOrder() async {
        let firstBatchEntered = AsyncGate()
        let releaseFirstBatch = AsyncGate()
        let consumerCalls = AtomicCounter()
        let delivered = RecordedBatches()

        let relay = FSEventsBatchRelay(priority: .utility) { batches in
            let call = consumerCalls.increment()
            if call == 1 {
                firstBatchEntered.open()
                await releaseFirstBatch.wait()
            }
            await delivered.append(batches)
        }

        // Batch 0 launches the single drain Task and pauses inside consumer.
        relay.enqueue(FSEventsBatch(paths: ["/p0"], flags: [0], eventIds: [1]))
        await firstBatchEntered.wait()

        // Enqueue 249 additional batches while drain Task #1 is still in flight.
        for idx in 1..<250 {
            relay.enqueue(
                FSEventsBatch(paths: ["/p\(idx)"], flags: [0], eventIds: [UInt64(idx + 1)])
            )
        }

        // Release drain Task #1 and wait for the relay to go idle.
        releaseFirstBatch.open()
        await relay.waitUntilIdle()

        let metrics = relay.metrics
        XCTAssertEqual(metrics.enqueuedBatchCount, 250)
        XCTAssertEqual(metrics.deliveredBatchCount, 250)
        XCTAssertEqual(
            metrics.peakConcurrentDrainTasks,
            1,
            "Relay must never run more than one concurrent drain Task"
        )
        XCTAssertLessThanOrEqual(
            metrics.launchedDrainTaskCount,
            2,
            "Relay must coalesce bursts into a single drain loop instead of spawning 250 Tasks"
        )

        let allBatches = await delivered.all()
        XCTAssertEqual(allBatches.count, 250)
        let deliveredIds = allBatches.compactMap(\.eventIds.first)
        XCTAssertEqual(deliveredIds, (1...250).map(UInt64.init), "Relay must preserve strict FIFO batch order")

        // Stopping relay drops subsequent enqueues without launching new Tasks.
        let launchedBeforeStop = relay.metrics.launchedDrainTaskCount
        relay.stop()
        relay.enqueue(FSEventsBatch(paths: ["/after-stop"], flags: [0], eventIds: [999]))
        await relay.waitUntilIdle()
        XCTAssertEqual(relay.metrics.launchedDrainTaskCount, launchedBeforeStop)
        let finalCount = await delivered.all().count
        XCTAssertEqual(finalCount, 250)
    }

    func testBatchRelayCollapsesBufferOverflowIntoSyntheticFullRescanBatch() async {
        let firstBatchEntered = AsyncGate()
        let releaseFirstBatch = AsyncGate()
        let consumerCalls = AtomicCounter()
        let delivered = RecordedBatches()

        let relay = FSEventsBatchRelay(maxBufferedBatches: 4, priority: .utility) { batches in
            let call = consumerCalls.increment()
            if call == 1 {
                firstBatchEntered.open()
                await releaseFirstBatch.wait()
            }
            await delivered.append(batches)
        }

        // Batch 0 starts draining and pauses.
        relay.enqueue(FSEventsBatch(paths: ["/p0"], flags: [0], eventIds: [1]))
        await firstBatchEntered.wait()

        // Enqueue 10 more batches (> maxBufferedBatches: 4), including a HistoryDone flag.
        for idx in 1...10 {
            let flag: UInt32 = (idx == 7) ? UInt32(kFSEventStreamEventFlagHistoryDone) : 0
            relay.enqueue(FSEventsBatch(paths: ["/p\(idx)"], flags: [flag], eventIds: [UInt64(idx + 1)]))
        }

        releaseFirstBatch.open()
        await relay.waitUntilIdle()

        let metrics = relay.metrics
        XCTAssertEqual(metrics.peakConcurrentDrainTasks, 1)
        XCTAssertGreaterThan(metrics.collapsedOverflowCount, 0)

        let allBatches = await delivered.all()
        var coalescer = AdaptiveBurstCoalescer()
        for batch in allBatches {
            coalescer.ingest(batch, now: 100.0)
        }
        let plan = coalescer.drain()
        XCTAssertTrue(plan.needsFullRescan, "Overflow collapse must signal full rescan via UserDropped")
        XCTAssertTrue(plan.sawHistoryDone, "Overflow collapse must preserve HistoryDone flag")
        XCTAssertEqual(plan.maxEventId, 11, "Overflow collapse must preserve maxEventId")
    }

    func testBatchRelayConcurrentProducersNeverExceedSingleDrainTask() async {
        let deliveredCount = AtomicCounter()
        let relay = FSEventsBatchRelay(priority: .utility) { batches in
            for _ in batches {
                deliveredCount.increment()
            }
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                DispatchQueue.concurrentPerform(iterations: 8) { worker in
                    for idx in 0..<50 {
                        let evId = UInt64(worker * 50 + idx + 1)
                        relay.enqueue(
                            FSEventsBatch(paths: ["/concurrent/\(worker)/\(idx)"], flags: [0], eventIds: [evId])
                        )
                    }
                }
                cont.resume()
            }
        }

        await relay.waitUntilIdle()
        let metrics = relay.metrics
        XCTAssertEqual(metrics.enqueuedBatchCount, 400)
        XCTAssertEqual(metrics.deliveredBatchCount, 400)
        XCTAssertEqual(deliveredCount.current, 400)
        XCTAssertEqual(metrics.peakConcurrentDrainTasks, 1)
        XCTAssertLessThan(metrics.launchedDrainTaskCount, 50)
    }

    // MARK: - HotDirectoryThrottle & Per-Directory Cooldown Tests

    func testHotDirectoryThrottlePolicyTiersSubtreeMatchingAndBoundedEviction() {
        let policy = HotDirectoryThrottle.Policy.default
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.005), 0.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.0249), 0.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.025), 15.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.090), 15.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.100), 60.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 0.200), 60.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 1.500), 225.0)
        XCTAssertEqual(policy.cooldownSeconds(forDuration: 3.000), 300.0)

        var throttle = HotDirectoryThrottle(
            policy: HotDirectoryThrottle.Policy(maxTrackedDirectories: 3)
        )
        let t0: CFAbsoluteTime = 1_000.0

        // Fast dir gets 0 cooldown.
        XCTAssertEqual(throttle.record(duration: 0.010, forPath: "/tmp/fast", now: t0), 0.0)
        XCTAssertNil(throttle.nextEligibleAt(forPath: "/tmp/fast", now: t0))

        // Heavy flat dir cools only exact path, NOT child directories.
        XCTAssertEqual(throttle.record(duration: 0.200, forPath: "/tmp/hot-flat", now: t0), 60.0)
        XCTAssertEqual(throttle.nextEligibleAt(forPath: "/tmp/hot-flat", now: t0 + 1.0), t0 + 60.0)
        XCTAssertNil(throttle.nextEligibleAt(forPath: "/tmp/hot-flat/child", now: t0 + 1.0))
        XCTAssertNil(throttle.nextEligibleAt(forPath: "/tmp/hot-flat", now: t0 + 60.0))

        // Rolled-up subtree cools both leaf and descendants, NOT siblings.
        XCTAssertEqual(
            throttle.record(duration: 1.500, forPath: "/repo/node_modules", isSubtree: true, now: t0),
            225.0
        )
        XCTAssertEqual(
            throttle.nextEligibleAt(forPath: "/repo/node_modules/pkg/dist", now: t0 + 5.0),
            t0 + 225.0
        )
        XCTAssertNil(throttle.nextEligibleAt(forPath: "/repo/src", now: t0 + 5.0))

        // Bounded eviction at maxTrackedDirectories == 3 evicts soonest-expiring entry first.
        _ = throttle.record(duration: 0.050, forPath: "/tmp/med-a", now: t0) // 15s (soonest)
        _ = throttle.record(duration: 0.500, forPath: "/tmp/heavy-b", now: t0) // 75s
        XCTAssertLessThanOrEqual(throttle.trackedCount, 3)
        XCTAssertNil(throttle.nextEligibleAt(forPath: "/tmp/med-a", now: t0 + 1.0), "Soonest-expiring entry must be evicted first")
        XCTAssertNotNil(throttle.nextEligibleAt(forPath: "/repo/node_modules", now: t0 + 1.0), "Longest-cooled hot entry must be retained")
    }

    func testReplayLossAfterBuildSchedulesRepairAndKeepsLiveUpdatesFlowing() async throws {
        let root = try makeTempDir("replay")
        let snapshots = try makeTempDir("replay-snapshots")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapshots)
        }
        let coordinator = DiskIndexCoordinator(baseDirectory: snapshots, startLiveWatcher: false)
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        await coordinator.enableVolume(rootPath: path, maxConcurrency: 1)
        for _ in 0..<100 {
            if await coordinator.isReady(forPath: path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let before = await coordinator.stats(forRoot: path)
        let watermark = try XCTUnwrap(before?.lastEventId)
        let loss = UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagMustScanSubDirs)
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [loss], eventIds: [watermark + 1]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        let status = await coordinator.slotDiagnostics(forRoot: path)
        XCTAssertEqual(status?.isBuilding, false)
        XCTAssertEqual(status?.isFullRescanPending, true)
        try Data([1]).write(to: root.appendingPathComponent("changed"))
        await coordinator.ingestBatch(FSEventsBatch(paths: [path], flags: [0], eventIds: [watermark + 2]), forRoot: path)
        await coordinator.flushPendingEvents(forRoot: path)
        let current = await coordinator.stats(forRoot: path)
        XCTAssertEqual(current?.totalFiles, 1)
        await coordinator.flushCheckpoints()
        let snapshot = VolumeIndexSnapshotStore.snapshotURL(forRootPath: path, baseDirectory: snapshots)
        XCTAssertEqual(VolumeDiskIndex.load(from: snapshot)?.lastEventId, watermark)
        await coordinator.disableVolume(rootPath: path)
        XCTAssertEqual(VolumeDiskIndex.load(from: snapshot)?.lastEventId, watermark)
    }

    func testWatchdogDefersQueuedAndIncomingWorkWithoutLosingEvents() async throws {
        let root = try makeTempDir("watchdog")
        let snapshots = try makeTempDir("watchdog-snapshots")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapshots)
        }
        let clock = TestClock(1000)
        let coordinator = DiskIndexCoordinator(baseDirectory: snapshots, config: .default,
                                                startLiveWatcher: false, nowProvider: { clock.now })
        let path = VolumeDiskIndex.canonicalizePath(root.path)
        await coordinator.enableVolume(rootPath: path, maxConcurrency: 1)
        for _ in 0..<100 {
            if await coordinator.isReady(forPath: path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let event = FSEventsBatch(paths: [path], flags: [0], eventIds: [55])
        await coordinator.ingestBatch(event, forRoot: path)
        await coordinator.backOffLiveIndex()
        clock.advance(by: 10)
        await coordinator.ingestBatch(event, forRoot: path)
        let status = await coordinator.slotDiagnostics(forRoot: path)
        XCTAssertEqual(status?.scheduledFlushDeadline, 1090)
        XCTAssertEqual(status?.pendingDirtyPathCount, 1)
        XCTAssertEqual(status?.latestEventId, 55)
        await coordinator.disableVolume(rootPath: path)
    }

    func testFastDirectoryReconcilesImmediatelyWithZeroCooldown() async throws {
        let root = try makeTempDir("ferro-cooldown-fast")
        let snapDir = try makeTempDir("ferro-cooldown-fast-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let dirFast = root.appendingPathComponent("fast", isDirectory: true)
        try FileManager.default.createDirectory(at: dirFast, withIntermediateDirectories: true)
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let canonicalFast = VolumeDiskIndex.canonicalizePath(dirFast.path)

        let clock = TestClock(10_000.0)
        let recordedPlans = RecordedPlans()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            throttlePolicy: .default,
            startLiveWatcher: false,
            nowProvider: { clock.now },
            reconcileExecutor: { snapshot, plan, _, wasDirty, _, _ in
                await recordedPlans.append(plan)
                var updated = snapshot
                if plan.maxEventId > updated.lastEventId {
                    updated.lastEventId = plan.maxEventId
                }
                let durations = Dictionary(uniqueKeysWithValues: plan.dirtyDirs.map { ($0, 0.005) })
                return DiskIndexCoordinator.ReconcileOutcome(
                    updated: updated,
                    didChange: false,
                    nextDirty: wasDirty,
                    didCheckpoint: false,
                    sawHistoryDone: plan.sawHistoryDone,
                    directoryDurations: durations
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let baseId = (await coord.stats(forRoot: canonicalRoot)?.lastEventId ?? 0) + 10
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalFast], flags: [0], eventIds: [baseId]),
            forRoot: canonicalRoot
        )
        let firstPlans = await recordedPlans.waitForCount(1, timeoutSeconds: 2.0)
        XCTAssertEqual(firstPlans?.count, 1)

        // Wait for finishFlush to settle and verify 0 cooled directories.
        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let diagAfterFirst = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagAfterFirst?.cooledDirectoryCount, 0)

        // Second event 0.1s later must reconcile immediately on normal debounce (0 cooldown).
        clock.advance(by: 0.1)
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalFast], flags: [0], eventIds: [baseId + 1]),
            forRoot: canonicalRoot
        )
        let secondPlans = await recordedPlans.waitForCount(2, timeoutSeconds: 2.0)
        XCTAssertEqual(secondPlans?.count, 2)
        XCTAssertEqual(secondPlans?.last?.dirtyDirs, [canonicalFast])
        await coord.disableVolume(rootPath: root.path)
    }

    func testSlowHotDirectoryEntersCooldownDefersReconcileWithoutBlockingFastSiblingAndDrainsOnExpiry() async throws {
        let root = try makeTempDir("ferro-cooldown-slow")
        let snapDir = try makeTempDir("ferro-cooldown-slow-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let dirSlow = root.appendingPathComponent("hot-tmp", isDirectory: true)
        let dirFast = root.appendingPathComponent("fast-work", isDirectory: true)
        try FileManager.default.createDirectory(at: dirSlow, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirFast, withIntermediateDirectories: true)
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let canonicalSlow = VolumeDiskIndex.canonicalizePath(dirSlow.path)
        let canonicalFast = VolumeDiskIndex.canonicalizePath(dirFast.path)

        let clock = TestClock(10_000.0)
        let recordedPlans = RecordedPlans()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            throttlePolicy: .default,
            startLiveWatcher: false,
            nowProvider: { clock.now },
            reconcileExecutor: { snapshot, plan, _, wasDirty, _, _ in
                await recordedPlans.append(plan)
                var updated = snapshot
                if plan.maxEventId > updated.lastEventId {
                    updated.lastEventId = plan.maxEventId
                }
                var durations: [String: TimeInterval] = [:]
                for dir in plan.dirtyDirs {
                    durations[dir] = (dir == canonicalSlow) ? 0.200 : 0.004
                }
                return DiskIndexCoordinator.ReconcileOutcome(
                    updated: updated,
                    didChange: false,
                    nextDirty: wasDirty,
                    didCheckpoint: false,
                    sawHistoryDone: plan.sawHistoryDone,
                    directoryDurations: durations
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        // Flush #1: slow hot dir reconciles once (200 ms -> 60s cooldown until 10_060.0).
        let baseId = (await coord.stats(forRoot: canonicalRoot)?.lastEventId ?? 0) + 10
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalSlow], flags: [0], eventIds: [baseId]),
            forRoot: canonicalRoot
        )
        let plans1 = await recordedPlans.waitForCount(1, timeoutSeconds: 2.0)
        XCTAssertEqual(plans1?.count, 1)
        XCTAssertEqual(plans1?.first?.dirtyDirs, [canonicalSlow])

        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let diagCooled = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagCooled?.cooledDirectoryCount, 1)

        // 1 second later: new FSEvents hit slow dir -> must stay deferred, scheduled for >= 10_060.0, NOT re-reconciled!
        clock.advance(by: 1.0)
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalSlow], flags: [0], eventIds: [baseId + 1]),
            forRoot: canonicalRoot
        )
        try await Task.sleep(for: .milliseconds(80))
        let diagDeferred = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagDeferred?.pendingDirtyPathCount, 1)
        XCTAssertEqual(diagDeferred?.hasFlushTask, true)
        XCTAssertGreaterThanOrEqual(
            diagDeferred?.scheduledFlushDeadline ?? 0,
            10_059.9,
            "Flush timer must sleep until cooldown expiry instead of spinning on 0.75s debounce"
        )
        // Explicit processFlush while still in cooldown must also keep slow dir deferred.
        await coord.processFlush(forRoot: canonicalRoot, forceCheckpoint: false)
        try await Task.sleep(for: .milliseconds(40))
        let plansStillOne = await recordedPlans.waitForCount(1, timeoutSeconds: 0.5)
        XCTAssertEqual(plansStillOne?.count, 1, "Slow hot directory must NOT re-reconcile during cooldown")

        // 2 seconds in: a fast sibling dir changes -> timer MUST pull earlier and reconcile fast dir immediately,
        // while keeping slow dir deferred and re-arming timer for 10_060.0!
        clock.advance(by: 1.0)
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalFast], flags: [0], eventIds: [baseId + 2]),
            forRoot: canonicalRoot
        )
        let plans2 = await recordedPlans.waitForCount(2, timeoutSeconds: 2.0)
        XCTAssertEqual(plans2?.count, 2)
        XCTAssertEqual(plans2?.last?.dirtyDirs, [canonicalFast], "Fast sibling must reconcile immediately without pulling slow dir early")

        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let diagAfterFast = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagAfterFast?.pendingDirtyPathCount, 1, "Slow hot dir must remain deferred after fast sibling drains")
        XCTAssertGreaterThanOrEqual(diagAfterFast?.scheduledFlushDeadline ?? 0, 10_059.9)

        // Advance past 60s cooldown expiry (10_060.5) -> slow dir reconciles cleanly and drains!
        clock.set(10_060.5)
        await coord.processFlush(forRoot: canonicalRoot, forceCheckpoint: false)
        let plans3 = await recordedPlans.waitForCount(3, timeoutSeconds: 2.0)
        XCTAssertEqual(plans3?.count, 3)
        XCTAssertEqual(plans3?.last?.dirtyDirs, [canonicalSlow])

        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false && diag?.pendingDirtyPathCount == 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let finalDiag = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(finalDiag?.pendingDirtyPathCount, 0)
        let finalEventId = await coord.stats(forRoot: canonicalRoot)?.lastEventId
        XCTAssertEqual(finalEventId, baseId + 2)
        await coord.disableVolume(rootPath: root.path)
    }

    func testDeferredSlowDirectoryWakesAutomaticallyOnRealCooldownTimer() async throws {
        let root = try makeTempDir("ferro-cooldown-timer")
        let snapDir = try makeTempDir("ferro-cooldown-timer-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let dirSlow = root.appendingPathComponent("slow-auto", isDirectory: true)
        try FileManager.default.createDirectory(at: dirSlow, withIntermediateDirectories: true)
        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let canonicalSlow = VolumeDiskIndex.canonicalizePath(dirSlow.path)
        let recordedPlans = RecordedPlans()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            throttlePolicy: HotDirectoryThrottle.Policy(
                fastThresholdSeconds: 0.025,
                heavyThresholdSeconds: 0.100,
                mediumMinCooldownSeconds: 0.15,
                mediumMultiplier: 1.0,
                heavyMinCooldownSeconds: 0.25,
                heavyMaxCooldownSeconds: 0.50,
                heavyMultiplier: 1.0,
                maxTrackedDirectories: 64
            ),
            startLiveWatcher: false,
            reconcileExecutor: { snapshot, plan, _, wasDirty, _, _ in
                await recordedPlans.append(plan)
                var updated = snapshot
                if plan.maxEventId > updated.lastEventId {
                    updated.lastEventId = plan.maxEventId
                }
                return DiskIndexCoordinator.ReconcileOutcome(
                    updated: updated,
                    didChange: false,
                    nextDirty: wasDirty,
                    didCheckpoint: false,
                    sawHistoryDone: plan.sawHistoryDone,
                    directoryDurations: [canonicalSlow: 0.200]
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        let baseId = (await coord.stats(forRoot: canonicalRoot)?.lastEventId ?? 0) + 10
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalSlow], flags: [0], eventIds: [baseId]),
            forRoot: canonicalRoot
        )
        let plans1 = await recordedPlans.waitForCount(1, timeoutSeconds: 2.0)
        XCTAssertEqual(plans1?.count, 1)

        for _ in 0..<40 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isReconciling == false { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        let secondIngestAt = CFAbsoluteTimeGetCurrent()
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalSlow], flags: [0], eventIds: [baseId + 1]),
            forRoot: canonicalRoot
        )

        // Must NOT fire within the 20ms normal debounce, but MUST auto-wake after ~250ms cooldown without manual flush!
        try await Task.sleep(for: .milliseconds(80))
        let countEarly = await recordedPlans.waitForCount(1, timeoutSeconds: 0.1)?.count
        XCTAssertEqual(countEarly, 1, "Deferred slow dir must still be sleeping during cooldown")

        let plans2 = await recordedPlans.waitForCount(2, timeoutSeconds: 2.0)
        let elapsed = CFAbsoluteTimeGetCurrent() - secondIngestAt
        XCTAssertEqual(plans2?.count, 2, "Deferred slow dir must auto-wake and drain when cooldown expires")
        XCTAssertGreaterThanOrEqual(elapsed, 0.18, "Auto-wakeup must wait for the cooldown window")
        await coord.disableVolume(rootPath: root.path)
    }

    func testScheduleFullBuildImmediatelyStopsOldWatcherAndRelay() async throws {
        let root = try makeTempDir("ferro-fullbuild-pause")
        let snapDir = try makeTempDir("ferro-fullbuild-pause-snap")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: snapDir)
        }

        let canonicalRoot = VolumeDiskIndex.canonicalizePath(root.path)
        let buildCount = AtomicCounter()
        let secondBuildEntered = AsyncGate()
        let releaseSecondBuild = AsyncGate()

        let coord = DiskIndexCoordinator(
            baseDirectory: snapDir,
            config: VolumeIndexConfig(largeFileThresholdBytes: 50_000, duplicateMinBytes: 50_000),
            coalescerConfiguration: AdaptiveBurstCoalescer.Configuration(
                normalDebounceSeconds: 0.02,
                burstDebounceSeconds: 0.05,
                burstThresholdPerTwoSeconds: 200,
                maxDirtyPaths: 10_000
            ),
            throttlePolicy: .default,
            startLiveWatcher: true,
            fullBuildExecutor: { rootPath, cfg, maxConcurrency, isCancelled, onProgress in
                let call = buildCount.increment()
                if call == 2 {
                    secondBuildEntered.open()
                    await releaseSecondBuild.wait()
                }
                return VolumeDiskIndex.buildFull(
                    rootPath: rootPath,
                    config: cfg,
                    maxConcurrency: maxConcurrency,
                    isCancelled: isCancelled,
                    onProgress: onProgress
                )
            }
        )

        await coord.enableVolume(rootPath: root.path, maxConcurrency: 2)
        for _ in 0..<60 {
            if await coord.isReady(forPath: root.path) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let diagLive = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagLive?.isWatcherActive, true)
        XCTAssertEqual(diagLive?.isRelayActive, true)
        XCTAssertEqual(diagLive?.isBuilding, false)

        // Trigger rebuildVolume -> old watcher and relay MUST stop immediately while build #2 is in flight!
        await coord.rebuildVolume(rootPath: root.path, maxConcurrency: 2)
        await secondBuildEntered.wait()

        let diagBuilding = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagBuilding?.isBuilding, true)
        XCTAssertEqual(diagBuilding?.isWatcherActive, false, "scheduleFullBuild must immediately stop the old FSEventsWatcher")
        XCTAssertEqual(diagBuilding?.isRelayActive, false, "scheduleFullBuild must immediately stop the old FSEventsBatchRelay")
        XCTAssertEqual(diagBuilding?.hasFlushTask, false)

        // Stray ingest during isBuilding must be ignored without accumulating dirty paths.
        await coord.ingestBatch(
            FSEventsBatch(paths: [canonicalRoot], flags: [0], eventIds: [999_999]),
            forRoot: canonicalRoot
        )
        let diagStillBuilding = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagStillBuilding?.pendingDirtyPathCount, 0)

        // Release build #2 -> fresh watcher and relay are active again!
        releaseSecondBuild.open()
        for _ in 0..<60 {
            let diag = await coord.slotDiagnostics(forRoot: canonicalRoot)
            if diag?.isBuilding == false && diag?.isWatcherActive == true {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let diagRestored = await coord.slotDiagnostics(forRoot: canonicalRoot)
        XCTAssertEqual(diagRestored?.isBuilding, false)
        XCTAssertEqual(diagRestored?.isWatcherActive, true)
        XCTAssertEqual(diagRestored?.isRelayActive, true)
        await coord.disableVolume(rootPath: root.path)
    }
}
