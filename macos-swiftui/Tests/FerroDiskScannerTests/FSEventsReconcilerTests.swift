import CoreServices
@testable import FerroDiskScanner
import Foundation
import XCTest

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
}
