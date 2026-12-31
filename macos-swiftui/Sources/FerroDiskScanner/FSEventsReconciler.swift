import CoreServices
import Darwin
import Foundation

// MARK: - Directory-Level FSEvents Watcher

public struct FSEventsBatch: Sendable {
    public let paths: [String]
    public let flags: [UInt32]
    public let eventIds: [UInt64]

    public init(paths: [String], flags: [UInt32], eventIds: [UInt64]) {
        self.paths = paths
        self.flags = flags
        self.eventIds = eventIds
    }
}

/// Zero-polling macOS kernel `FSEventStream` wrapper operating strictly at directory granularity.
/// Intentionally omits `kFSEventStreamCreateFlagFileEvents` and `kFSEventStreamCreateFlagIgnoreSelf`
/// so build storms collapse into single directory events and FerroDisk's own Trash moves reconcile live.
public final class FSEventsWatcher: @unchecked Sendable {
    public typealias Handler = @Sendable (FSEventsBatch) -> Void

    private final class CallbackBox {
        let handler: Handler
        init(_ handler: @escaping Handler) {
            self.handler = handler
        }
    }

    private let lock = NSLock()
    private let queue: DispatchQueue
    private var stream: FSEventStreamRef?
    private var callbackBox: CallbackBox?

    public let rootPath: String

    public init(
        rootPath: String,
        sinceWhen: UInt64,
        latencySeconds: TimeInterval = 0.75,
        handler: @escaping Handler
    ) {
        self.rootPath = VolumeDiskIndex.canonicalizePath(rootPath)
        self.queue = DispatchQueue(label: "ai.helms.ferrodisk.fsevents", qos: .utility)

        let box = CallbackBox(handler)
        self.callbackBox = box

        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let pathsToWatch = [self.rootPath] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagWatchRoot
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, eventIds in
            guard let info, numEvents > 0 else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = unsafeBitCast(eventPaths, to: NSArray.self)

            var paths: [String] = []
            var flagsOut: [UInt32] = []
            var idsOut: [UInt64] = []
            paths.reserveCapacity(numEvents)
            flagsOut.reserveCapacity(numEvents)
            idsOut.reserveCapacity(numEvents)

            for idx in 0..<numEvents {
                if let p = cfPaths[idx] as? String {
                    paths.append(p)
                    flagsOut.append(eventFlags[idx])
                    idsOut.append(eventIds[idx])
                }
            }
            if !paths.isEmpty {
                box.handler(FSEventsBatch(paths: paths, flags: flagsOut, eventIds: idsOut))
            }
        }

        let startEventId = (sinceWhen == 0) ? FSEventStreamEventId(kFSEventStreamEventIdSinceNow) : FSEventStreamEventId(sinceWhen)

        if let ref = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &ctx,
            pathsToWatch,
            startEventId,
            latencySeconds,
            flags
        ) {
            FSEventStreamSetDispatchQueue(ref, queue)
            FSEventStreamStart(ref)
            self.stream = ref
        }
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stream != nil
    }

    public func stop() {
        lock.lock()
        guard let ref = stream else {
            lock.unlock()
            return
        }
        stream = nil
        lock.unlock()

        FSEventStreamStop(ref)
        FSEventStreamInvalidate(ref)
        FSEventStreamRelease(ref)
        callbackBox = nil
    }

    deinit {
        stop()
    }
}

// MARK: - Single-Task Coalescing Batch Relay

public struct FSEventsBatchRelayMetrics: Sendable, Equatable {
    public let enqueuedBatchCount: Int
    public let deliveredBatchCount: Int
    public let launchedDrainTaskCount: Int
    public let peakConcurrentDrainTasks: Int
    public let collapsedOverflowCount: Int

    public init(
        enqueuedBatchCount: Int,
        deliveredBatchCount: Int,
        launchedDrainTaskCount: Int,
        peakConcurrentDrainTasks: Int,
        collapsedOverflowCount: Int
    ) {
        self.enqueuedBatchCount = enqueuedBatchCount
        self.deliveredBatchCount = deliveredBatchCount
        self.launchedDrainTaskCount = launchedDrainTaskCount
        self.peakConcurrentDrainTasks = peakConcurrentDrainTasks
        self.collapsedOverflowCount = collapsedOverflowCount
    }
}

/// Thread-safe coalescing mailbox bridging synchronous FSEvents callbacks into an async consumer
/// with at most one in-flight drain `Task`, strict FIFO ordering, and bounded overflow collapse.
public final class FSEventsBatchRelay: @unchecked Sendable {
    public typealias Consumer = @Sendable ([FSEventsBatch]) async -> Void

    public let maxBufferedBatches: Int
    private let priority: TaskPriority
    private let consumer: Consumer

    private let lock = NSLock()
    private var pendingBatches: [FSEventsBatch] = []
    private var isDraining = false
    private var isStopped = false
    private var drainTask: Task<Void, Never>?
    private var activeDrainTasks = 0
    private var enqueuedBatchCount = 0
    private var deliveredBatchCount = 0
    private var launchedDrainTaskCount = 0
    private var peakConcurrentDrainTasks = 0
    private var collapsedOverflowCount = 0

    public init(
        maxBufferedBatches: Int = 4_096,
        priority: TaskPriority = .utility,
        consumer: @escaping Consumer
    ) {
        self.maxBufferedBatches = max(1, maxBufferedBatches)
        self.priority = priority
        self.consumer = consumer
    }

    public func enqueue(_ batch: FSEventsBatch) {
        lock.withLock {
            if isStopped {
                return
            }
            enqueuedBatchCount += 1
            if pendingBatches.count >= maxBufferedBatches {
                collapsePendingLocked(including: batch)
            } else {
                pendingBatches.append(batch)
            }

            if isDraining {
                return
            }

            isDraining = true
            launchedDrainTaskCount += 1
            let consumer = self.consumer
            drainTask = Task<Void, Never>(priority: priority) { [weak self] in
                guard let self else { return }
                await self.runDrainLoop(consumer: consumer)
            }
        }
    }

    public func stop() {
        let task: Task<Void, Never>? = lock.withLock {
            isStopped = true
            pendingBatches.removeAll(keepingCapacity: false)
            let existing = drainTask
            drainTask = nil
            isDraining = false
            return existing
        }
        task?.cancel()
    }

    /// Waits until all currently queued batches have been delivered to `consumer`.
    public func waitUntilIdle() async {
        while true {
            let activeTask: Task<Void, Never>? = lock.withLock {
                isStopped ? nil : drainTask
            }
            guard let activeTask else { return }
            await activeTask.value
        }
    }

    public var metrics: FSEventsBatchRelayMetrics {
        lock.withLock {
            FSEventsBatchRelayMetrics(
                enqueuedBatchCount: enqueuedBatchCount,
                deliveredBatchCount: deliveredBatchCount,
                launchedDrainTaskCount: launchedDrainTaskCount,
                peakConcurrentDrainTasks: peakConcurrentDrainTasks,
                collapsedOverflowCount: collapsedOverflowCount
            )
        }
    }

    private func runDrainLoop(consumer: @escaping Consumer) async {
        let started: Bool = lock.withLock {
            if isStopped {
                isDraining = false
                drainTask = nil
                return false
            }
            activeDrainTasks += 1
            if activeDrainTasks > peakConcurrentDrainTasks {
                peakConcurrentDrainTasks = activeDrainTasks
            }
            return true
        }
        guard started else { return }

        while true {
            let batchesToDeliver: [FSEventsBatch]? = lock.withLock {
                if isStopped || pendingBatches.isEmpty {
                    activeDrainTasks -= 1
                    isDraining = false
                    drainTask = nil
                    return nil
                }
                let batchChunk = pendingBatches
                pendingBatches.removeAll(keepingCapacity: pendingBatches.capacity <= 64)
                deliveredBatchCount += batchChunk.count
                return batchChunk
            }
            guard let batchesToDeliver else { return }
            await consumer(batchesToDeliver)
        }
    }

    private func collapsePendingLocked(including incoming: FSEventsBatch) {
        var maxId: UInt64 = 0
        var sawHistoryDone = false

        func scan(_ batch: FSEventsBatch) {
            let count = min(batch.flags.count, batch.eventIds.count)
            for idx in 0..<count {
                let evId = batch.eventIds[idx]
                if evId > maxId {
                    maxId = evId
                }
                if (batch.flags[idx] & UInt32(kFSEventStreamEventFlagHistoryDone)) != 0 {
                    sawHistoryDone = true
                }
            }
        }

        for batch in pendingBatches {
            scan(batch)
        }
        scan(incoming)

        var collapsedPaths: [String] = ["/"]
        var collapsedFlags: [UInt32] = [UInt32(kFSEventStreamEventFlagUserDropped)]
        var collapsedIds: [UInt64] = [maxId]
        if sawHistoryDone {
            collapsedPaths.append("/")
            collapsedFlags.append(UInt32(kFSEventStreamEventFlagHistoryDone))
            collapsedIds.append(maxId)
        }

        pendingBatches.removeAll(keepingCapacity: false)
        pendingBatches.append(
            FSEventsBatch(paths: collapsedPaths, flags: collapsedFlags, eventIds: collapsedIds)
        )
        collapsedOverflowCount += 1
    }

    deinit {
        stop()
    }
}

// MARK: - Adaptive Burst Coalescer

/// Collapses directory bursts (e.g. `cargo build` or `pnpm install`) and deduplicates nested
/// paths so incremental reconciliation never contends with foreground apps.
public struct AdaptiveBurstCoalescer: Sendable {
    public typealias PathCanonicalizer = @Sendable (String) -> String

    public struct Configuration: Sendable, Equatable {
        public let normalDebounceSeconds: TimeInterval
        public let burstDebounceSeconds: TimeInterval
        public let burstThresholdPerTwoSeconds: Int
        public let maxDirtyPaths: Int

        public init(
            normalDebounceSeconds: TimeInterval = 0.75,
            burstDebounceSeconds: TimeInterval = 3.0,
            burstThresholdPerTwoSeconds: Int = 200,
            maxDirtyPaths: Int = 10_000
        ) {
            self.normalDebounceSeconds = normalDebounceSeconds
            self.burstDebounceSeconds = burstDebounceSeconds
            self.burstThresholdPerTwoSeconds = max(1, burstThresholdPerTwoSeconds)
            self.maxDirtyPaths = max(1, maxDirtyPaths)
        }

        public static let `default` = Configuration()
    }

    public struct FlushPlan: Sendable {
        public let dirtyDirs: [String]
        public let dirtySubtrees: [String]
        public let maxEventId: UInt64
        public let sawHistoryDone: Bool
        public let needsFullRescan: Bool
    }

    private var dirtyDirs: Set<String> = []
    private var dirtySubtrees: Set<String> = []
    private var maxEventId: UInt64 = 0
    private var sawHistoryDone = false
    private var needsFullRescan = false
    private var eventTimestamps: [CFAbsoluteTime] = []
    private var eventTimestampsHead = 0

    public let normalDebounceSeconds: TimeInterval
    public let burstDebounceSeconds: TimeInterval
    public let burstThresholdPerTwoSeconds: Int
    public let maxDirtyPaths: Int
    private let canonicalizePath: PathCanonicalizer

    public init(
        normalDebounceSeconds: TimeInterval = 0.75,
        burstDebounceSeconds: TimeInterval = 3.0,
        burstThresholdPerTwoSeconds: Int = 200,
        maxDirtyPaths: Int = 10_000,
        canonicalizePath: @escaping PathCanonicalizer = VolumeDiskIndex.canonicalizePath
    ) {
        self.normalDebounceSeconds = normalDebounceSeconds
        self.burstDebounceSeconds = burstDebounceSeconds
        self.burstThresholdPerTwoSeconds = max(1, burstThresholdPerTwoSeconds)
        self.maxDirtyPaths = max(1, maxDirtyPaths)
        self.canonicalizePath = canonicalizePath
    }

    public init(
        configuration: Configuration,
        canonicalizePath: @escaping PathCanonicalizer = VolumeDiskIndex.canonicalizePath
    ) {
        self.init(
            normalDebounceSeconds: configuration.normalDebounceSeconds,
            burstDebounceSeconds: configuration.burstDebounceSeconds,
            burstThresholdPerTwoSeconds: configuration.burstThresholdPerTwoSeconds,
            maxDirtyPaths: configuration.maxDirtyPaths,
            canonicalizePath: canonicalizePath
        )
    }

    public var hasPendingWork: Bool {
        !dirtyDirs.isEmpty || !dirtySubtrees.isEmpty || sawHistoryDone || needsFullRescan
    }

    public var pendingDirtyPathCount: Int {
        dirtyDirs.count + dirtySubtrees.count
    }

    public var isFullRescanPending: Bool {
        needsFullRescan
    }

    public var latestEventId: UInt64 {
        maxEventId
    }

    public mutating func ingest(_ batch: FSEventsBatch, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        recordBatchTimestamp(now)

        let count = min(batch.paths.count, min(batch.flags.count, batch.eventIds.count))
        for idx in 0..<count {
            let evId = batch.eventIds[idx]
            if evId > maxEventId {
                maxEventId = evId
            }

            let flag = batch.flags[idx]
            if (flag & UInt32(kFSEventStreamEventFlagHistoryDone)) != 0 {
                sawHistoryDone = true
                continue
            }

            if needsFullRescan {
                continue
            }

            if (flag & UInt32(kFSEventStreamEventFlagEventIdsWrapped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagKernelDropped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagUserDropped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagRootChanged)) != 0 {
                escalateToFullRescan()
                continue
            }

            let path = canonicalizePath(batch.paths[idx])
            if (flag & UInt32(kFSEventStreamEventFlagMustScanSubDirs)) != 0 {
                dirtySubtrees.insert(path)
            } else {
                dirtyDirs.insert(path)
            }

            if dirtyDirs.count + dirtySubtrees.count >= maxDirtyPaths {
                escalateToFullRescan()
            }
        }
    }

    public func currentDebounceSeconds() -> TimeInterval {
        if (eventTimestamps.count - eventTimestampsHead) >= burstThresholdPerTwoSeconds {
            return burstDebounceSeconds
        }
        return normalDebounceSeconds
    }

    public mutating func drain() -> FlushPlan {
        if needsFullRescan {
            let plan = FlushPlan(
                dirtyDirs: [],
                dirtySubtrees: [],
                maxEventId: maxEventId,
                sawHistoryDone: sawHistoryDone,
                needsFullRescan: true
            )
            dirtyDirs.removeAll(keepingCapacity: false)
            dirtySubtrees.removeAll(keepingCapacity: false)
            sawHistoryDone = false
            needsFullRescan = false
            return plan
        }

        let subtrees = dirtySubtrees.sorted { $0.count < $1.count }
        var collapsedSubtrees: [String] = []
        for candidate in subtrees {
            let covered = collapsedSubtrees.contains { root in
                root == "/" || candidate == root || candidate.hasPrefix(root + "/")
            }
            if !covered {
                collapsedSubtrees.append(candidate)
            }
        }

        let filteredDirs = dirtyDirs.filter { dir in
            !collapsedSubtrees.contains { root in
                root == "/" || dir == root || dir.hasPrefix(root + "/")
            }
        }.sorted()

        let plan = FlushPlan(
            dirtyDirs: filteredDirs,
            dirtySubtrees: collapsedSubtrees,
            maxEventId: maxEventId,
            sawHistoryDone: sawHistoryDone,
            needsFullRescan: false
        )
        dirtyDirs.removeAll(keepingCapacity: dirtyDirs.capacity <= 512)
        dirtySubtrees.removeAll(keepingCapacity: dirtySubtrees.capacity <= 512)
        sawHistoryDone = false
        needsFullRescan = false
        return plan
    }

    private mutating func escalateToFullRescan() {
        needsFullRescan = true
        dirtyDirs.removeAll(keepingCapacity: false)
        dirtySubtrees.removeAll(keepingCapacity: false)
    }

    private mutating func recordBatchTimestamp(_ now: CFAbsoluteTime) {
        let cutoff = now - 2.0
        while eventTimestampsHead < eventTimestamps.count && eventTimestamps[eventTimestampsHead] < cutoff {
            eventTimestampsHead += 1
        }
        eventTimestamps.append(now)
        let activeCount = eventTimestamps.count - eventTimestampsHead
        if activeCount > burstThresholdPerTwoSeconds {
            eventTimestampsHead += (activeCount - burstThresholdPerTwoSeconds)
        }
        if eventTimestampsHead >= 256 && eventTimestampsHead * 2 >= eventTimestamps.count {
            eventTimestamps.removeFirst(eventTimestampsHead)
            eventTimestampsHead = 0
        }
    }
}

// MARK: - Unified Per-Volume Disk Index Coordinator

/// Manages zero-daemon live `VolumeDiskIndex` instances backed by `FSEvents` journal replay
/// and atomic binary checkpoints (`index.ferroidx`).
public actor DiskIndexCoordinator {
    public static let shared = DiskIndexCoordinator()

    public typealias StatsHandler = @Sendable (VolumeIndexStats) -> Void

    struct ReconcileOutcome: Sendable {
        let updated: VolumeDiskIndex
        let didChange: Bool
        let nextDirty: Bool
        let didCheckpoint: Bool
        let sawHistoryDone: Bool
    }

    typealias ReconcileExecutor = @Sendable (
        VolumeDiskIndex,
        AdaptiveBurstCoalescer.FlushPlan,
        String,
        Bool,
        Bool,
        URL
    ) async -> ReconcileOutcome

    struct SlotDiagnostics: Sendable, Equatable {
        let isReconciling: Bool
        let hasFlushTask: Bool
        let flushGeneration: UInt64
        let pendingDirtyPathCount: Int
        let isFullRescanPending: Bool
        let latestEventId: UInt64
    }

    /// Reference-backed actor-isolated slot so mutating `coalescer` on every FSEvents batch
    /// keeps `Set` storage uniquely referenced ($O(1)$ inserts, zero copy-on-write thrash).
    private final class VolumeSlot {
        let slotToken: UInt64
        var index: VolumeDiskIndex
        var coalescer: AdaptiveBurstCoalescer
        var watcher: FSEventsWatcher?
        var batchRelay: FSEventsBatchRelay?
        var flushTask: Task<Void, Never>?
        var flushGeneration: UInt64
        var isDirty: Bool
        var lastCheckpointAt: Date
        var isCatchingUp: Bool
        var isWatchingLive: Bool
        var isBuilding: Bool
        var isReconciling: Bool
        var onChange: StatsHandler?

        init(
            slotToken: UInt64,
            index: VolumeDiskIndex,
            coalescer: AdaptiveBurstCoalescer,
            watcher: FSEventsWatcher?,
            batchRelay: FSEventsBatchRelay?,
            flushTask: Task<Void, Never>?,
            flushGeneration: UInt64 = 0,
            isDirty: Bool,
            lastCheckpointAt: Date,
            isCatchingUp: Bool,
            isWatchingLive: Bool,
            isBuilding: Bool,
            isReconciling: Bool,
            onChange: StatsHandler?
        ) {
            self.slotToken = slotToken
            self.index = index
            self.coalescer = coalescer
            self.watcher = watcher
            self.batchRelay = batchRelay
            self.flushTask = flushTask
            self.flushGeneration = flushGeneration
            self.isDirty = isDirty
            self.lastCheckpointAt = lastCheckpointAt
            self.isCatchingUp = isCatchingUp
            self.isWatchingLive = isWatchingLive
            self.isBuilding = isBuilding
            self.isReconciling = isReconciling
            self.onChange = onChange
        }

        func teardown() {
            flushTask?.cancel()
            flushTask = nil
            watcher?.stop()
            watcher = nil
            batchRelay?.stop()
            batchRelay = nil
        }

        deinit {
            flushTask?.cancel()
            watcher?.stop()
            batchRelay?.stop()
        }
    }

    private let baseDirectory: URL
    private let config: VolumeIndexConfig
    private let coalescerConfiguration: AdaptiveBurstCoalescer.Configuration
    private let startLiveWatcher: Bool
    private let reconcileExecutor: ReconcileExecutor
    private var slots: [String: VolumeSlot] = [:]
    private var nextSlotToken: UInt64 = 1
    private var buildingRoots: Set<String> = []
    private var buildTasks: [String: Task<Void, Never>] = [:]

    public init(
        baseDirectory: URL? = nil,
        config: VolumeIndexConfig = .default,
        coalescerConfiguration: AdaptiveBurstCoalescer.Configuration = .default
    ) {
        self.baseDirectory = baseDirectory ?? VolumeIndexSnapshotStore.defaultDirectoryURL()
        self.config = config
        self.coalescerConfiguration = coalescerConfiguration
        self.startLiveWatcher = true
        self.reconcileExecutor = Self.defaultReconcileExecutor
    }

    init(
        baseDirectory: URL? = nil,
        config: VolumeIndexConfig = .default,
        coalescerConfiguration: AdaptiveBurstCoalescer.Configuration = .default,
        startLiveWatcher: Bool,
        reconcileExecutor: ReconcileExecutor? = nil
    ) {
        self.baseDirectory = baseDirectory ?? VolumeIndexSnapshotStore.defaultDirectoryURL()
        self.config = config
        self.coalescerConfiguration = coalescerConfiguration
        self.startLiveWatcher = startLiveWatcher
        self.reconcileExecutor = reconcileExecutor ?? Self.defaultReconcileExecutor
    }

    // MARK: - Lifecycle

    public func startBootVolume(
        maxConcurrency: Int = 4,
        onChange: StatsHandler? = nil
    ) {
        enableVolume(rootPath: "/", maxConcurrency: maxConcurrency, onChange: onChange)
    }

    public func enableVolume(
        rootPath: String,
        maxConcurrency: Int = 4,
        onChange: StatsHandler? = nil
    ) {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        if let existing = slots[canonical] {
            existing.onChange = onChange
            if let cb = onChange {
                cb(existing.index.stats(
                    isBuilding: existing.isBuilding,
                    isCatchingUp: existing.isCatchingUp,
                    isWatchingLive: existing.isWatchingLive
                ))
            }
            return
        }
        if buildingRoots.contains(canonical) {
            return
        }

        let snapURL = VolumeIndexSnapshotStore.snapshotURL(forRootPath: canonical, baseDirectory: baseDirectory)
        let liveUUID = VolumeDiskIndex.resolveVolumeUUID(forPath: canonical)

        if let loaded = VolumeDiskIndex.load(from: snapURL),
           loaded.rootPath == canonical,
           loaded.lastEventId != 0,
           (liveUUID.isEmpty || loaded.volumeUUID.isEmpty || loaded.volumeUUID == liveUUID) {
            let (watcher, relay) = makeWatcherAndRelay(rootPath: canonical, sinceWhen: loaded.lastEventId)
            let token = allocateSlotToken()
            let slot = VolumeSlot(
                slotToken: token,
                index: loaded,
                coalescer: AdaptiveBurstCoalescer(configuration: coalescerConfiguration),
                watcher: watcher,
                batchRelay: relay,
                flushTask: nil,
                isDirty: false,
                lastCheckpointAt: Date(),
                isCatchingUp: true,
                isWatchingLive: false,
                isBuilding: false,
                isReconciling: false,
                onChange: onChange
            )
            slots[canonical] = slot
            if let cb = onChange {
                cb(loaded.stats(isBuilding: false, isCatchingUp: true, isWatchingLive: false))
            }
            return
        }

        scheduleFullBuild(rootPath: canonical, maxConcurrency: maxConcurrency, onChange: onChange)
    }

    public func disableVolume(rootPath: String) {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        buildTasks[canonical]?.cancel()
        buildTasks.removeValue(forKey: canonical)
        buildingRoots.remove(canonical)

        guard let slot = slots.removeValue(forKey: canonical) else { return }
        slot.teardown()
        if slot.isDirty {
            let url = VolumeIndexSnapshotStore.snapshotURL(forRootPath: canonical, baseDirectory: baseDirectory)
            try? slot.index.save(to: url)
        }
    }

    public func rebuildVolume(
        rootPath: String,
        maxConcurrency: Int = 4,
        onChange: StatsHandler? = nil
    ) {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        let existingHandler = onChange ?? slots[canonical]?.onChange
        buildTasks[canonical]?.cancel()
        buildTasks.removeValue(forKey: canonical)
        buildingRoots.remove(canonical)
        scheduleFullBuild(rootPath: canonical, maxConcurrency: maxConcurrency, onChange: existingHandler)
    }

    public func flushCheckpoints() {
        for (root, slot) in slots where slot.isDirty {
            let url = VolumeIndexSnapshotStore.snapshotURL(forRootPath: root, baseDirectory: baseDirectory)
            try? slot.index.save(to: url)
            slot.isDirty = false
            slot.lastCheckpointAt = Date()
        }
    }

    public func enabledVolumes() -> [String] {
        slots.keys.sorted()
    }

    // MARK: - Queries (Routed to Most Specific Ready Index)

    public func stats(forRoot rootPath: String) -> VolumeIndexStats? {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard let slot = slots[canonical] else { return nil }
        return slot.index.stats(
            isBuilding: slot.isBuilding,
            isCatchingUp: slot.isCatchingUp,
            isWatchingLive: slot.isWatchingLive
        )
    }

    public func isReady(forPath path: String) -> Bool {
        bestSlotKey(forPath: path) != nil
    }

    public func directChildren(
        atPath path: String,
        excludedPatterns: [String] = []
    ) -> IndexedDirectoryListing? {
        guard let key = bestSlotKey(forPath: path), let slot = slots[key] else { return nil }
        return slot.index.directChildren(atPath: path, excludedPatterns: excludedPatterns)
    }

    public func largeFiles(
        under path: String,
        minimumBytes: Int64,
        includeHidden: Bool = true,
        excludedPatterns: [String] = [],
        limit: Int = 2_000
    ) -> [IndexedLargeFile]? {
        guard let key = bestSlotKey(forPath: path), let slot = slots[key] else { return nil }
        guard minimumBytes >= slot.index.config.largeFileThresholdBytes else { return nil }
        return slot.index.largeFiles(
            under: path,
            minimumBytes: minimumBytes,
            includeHidden: includeHidden,
            excludedPatterns: excludedPatterns,
            limit: limit
        )
    }

    public func duplicateSizeBuckets(
        under path: String,
        minimumBytes: Int64,
        includeHidden: Bool = true,
        excludedPatterns: [String] = []
    ) -> [Int64: [IndexedDuplicateCandidate]]? {
        guard let key = bestSlotKey(forPath: path), let slot = slots[key] else { return nil }
        guard minimumBytes >= slot.index.config.duplicateMinBytes else { return nil }
        return slot.index.duplicateSizeBuckets(
            under: path,
            minimumBytes: minimumBytes,
            includeHidden: includeHidden,
            excludedPatterns: excludedPatterns
        )
    }

    public func subtreeTotals(atPath path: String) -> IndexedSubtreeTotals? {
        guard let key = bestSlotKey(forPath: path), let slot = slots[key] else { return nil }
        return slot.index.subtreeTotals(atPath: path)
    }

    /// Force an immediate reconcile flush on a volume (useful in tests and after app-initiated Trash moves).
    public func flushPendingEvents(forRoot rootPath: String) async {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        if let relay = slots[canonical]?.batchRelay {
            await relay.waitUntilIdle()
        }
        await waitUntilNotReconciling(forRoot: canonical)
        processFlush(forRoot: canonical, forceCheckpoint: false)
        await waitUntilNotReconciling(forRoot: canonical)
    }

    private func waitUntilNotReconciling(forRoot rootPath: String) async {
        for _ in 0..<200 {
            guard slots[rootPath]?.isReconciling == true else { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    // MARK: - Internal Build & FSEvents Pipeline

    private final class BuildProgressEmitter: @unchecked Sendable {
        private let lock = NSLock()
        private var lastEmitTime: CFAbsoluteTime = 0
        private let rootPath: String
        private let volumeUUID: String
        private let handler: StatsHandler

        init(rootPath: String, volumeUUID: String, handler: @escaping StatsHandler) {
            self.rootPath = rootPath
            self.volumeUUID = volumeUUID
            self.handler = handler
        }

        func emit(_ prog: VolumeIndexBuildProgress) {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            let shouldEmit = (now - lastEmitTime) >= 1.0
            if shouldEmit { lastEmitTime = now }
            lock.unlock()
            guard shouldEmit else { return }
            handler(VolumeIndexStats(
                rootPath: rootPath,
                volumeUUID: volumeUUID,
                totalBytes: prog.bytesScanned,
                totalFiles: prog.filesScanned,
                totalDirs: prog.dirsScanned,
                restrictedDirs: prog.restrictedDirs,
                largeFileCount: 0,
                duplicateCandidateCount: 0,
                lastEventId: 0,
                revision: 0,
                isBuilding: true,
                isCatchingUp: false,
                isWatchingLive: false,
                lastUpdatedAt: Date(),
                sampleRestrictedPaths: []
            ))
        }
    }

    private func allocateSlotToken() -> UInt64 {
        let token = nextSlotToken
        nextSlotToken &+= 1
        return token
    }

    private func scheduleFullBuild(
        rootPath: String,
        maxConcurrency: Int,
        onChange: StatsHandler?
    ) {
        buildingRoots.insert(rootPath)
        if let existing = slots[rootPath] {
            existing.isBuilding = true
            existing.onChange = onChange ?? existing.onChange
            if let cb = existing.onChange {
                cb(existing.index.stats(isBuilding: true, isCatchingUp: existing.isCatchingUp, isWatchingLive: existing.isWatchingLive))
            }
        } else if let cb = onChange {
            cb(VolumeIndexStats(
                rootPath: rootPath,
                volumeUUID: VolumeDiskIndex.resolveVolumeUUID(forPath: rootPath),
                totalBytes: 0,
                totalFiles: 0,
                totalDirs: 0,
                restrictedDirs: 0,
                largeFileCount: 0,
                duplicateCandidateCount: 0,
                lastEventId: 0,
                revision: 0,
                isBuilding: true,
                isCatchingUp: false,
                isWatchingLive: false,
                lastUpdatedAt: Date(),
                sampleRestrictedPaths: []
            ))
        }

        let cfg = config
        let baseDir = baseDirectory
        let volUUID = VolumeDiskIndex.resolveVolumeUUID(forPath: rootPath)
        let emitter = onChange.map { BuildProgressEmitter(rootPath: rootPath, volumeUUID: volUUID, handler: $0) }
        let progressCb: (@Sendable (VolumeIndexBuildProgress) -> Void)?
        if let emitter {
            progressCb = { prog in emitter.emit(prog) }
        } else {
            progressCb = nil
        }
        buildTasks[rootPath] = Task { [weak self] in
            let built = await Task.detached(priority: .utility) { () -> VolumeDiskIndex? in
                let idx = VolumeDiskIndex.buildFull(
                    rootPath: rootPath,
                    config: cfg,
                    maxConcurrency: maxConcurrency,
                    isCancelled: { Task.isCancelled },
                    onProgress: progressCb
                )
                if let idx {
                    let url = VolumeIndexSnapshotStore.snapshotURL(forRootPath: rootPath, baseDirectory: baseDir)
                    try? idx.save(to: url)
                }
                return idx
            }.value

            guard let self else { return }
            await self.finishFullBuild(rootPath: rootPath, built: built, onChange: onChange)
        }
    }

    private func finishFullBuild(rootPath: String, built: VolumeDiskIndex?, onChange: StatsHandler?) {
        buildingRoots.remove(rootPath)
        buildTasks.removeValue(forKey: rootPath)

        guard let built else {
            if let existing = slots[rootPath] {
                existing.isBuilding = false
            }
            return
        }

        let previousHandler = slots[rootPath]?.onChange
        if let prev = slots[rootPath] {
            prev.teardown()
        }

        let handler = onChange ?? previousHandler
        let (watcher, relay) = makeWatcherAndRelay(rootPath: rootPath, sinceWhen: built.lastEventId)
        let isWatchingLive = watcher?.isRunning ?? false
        let token = allocateSlotToken()
        slots[rootPath] = VolumeSlot(
            slotToken: token,
            index: built,
            coalescer: AdaptiveBurstCoalescer(configuration: coalescerConfiguration),
            watcher: watcher,
            batchRelay: relay,
            flushTask: nil,
            isDirty: false,
            lastCheckpointAt: Date(),
            isCatchingUp: false,
            isWatchingLive: isWatchingLive,
            isBuilding: false,
            isReconciling: false,
            onChange: handler
        )
        if let cb = handler {
            cb(built.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: isWatchingLive))
        }
    }

    private func makeWatcherAndRelay(
        rootPath: String,
        sinceWhen: UInt64
    ) -> (watcher: FSEventsWatcher?, relay: FSEventsBatchRelay) {
        let relay = FSEventsBatchRelay(priority: .utility) { [weak self] batches in
            guard let self else { return }
            await self.ingestBatches(batches, forRoot: rootPath)
        }
        guard startLiveWatcher else {
            return (nil, relay)
        }
        let watcher = FSEventsWatcher(rootPath: rootPath, sinceWhen: sinceWhen, latencySeconds: 0.75) { batch in
            relay.enqueue(batch)
        }
        return (watcher, relay)
    }

    func ingestBatch(_ batch: FSEventsBatch, forRoot rootPath: String) {
        ingestBatches([batch], forRoot: rootPath)
    }

    func ingestBatches(_ batches: [FSEventsBatch], forRoot rootPath: String) {
        guard let slot = slots[rootPath] else { return }
        for batch in batches {
            slot.coalescer.ingest(batch)
        }
        scheduleFlushIfNeeded(for: slot, rootPath: rootPath)
    }

    func slotDiagnostics(forRoot rootPath: String) -> SlotDiagnostics? {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard let slot = slots[canonical] else { return nil }
        return SlotDiagnostics(
            isReconciling: slot.isReconciling,
            hasFlushTask: slot.flushTask != nil,
            flushGeneration: slot.flushGeneration,
            pendingDirtyPathCount: slot.coalescer.pendingDirtyPathCount,
            isFullRescanPending: slot.coalescer.isFullRescanPending,
            latestEventId: slot.coalescer.latestEventId
        )
    }

    func scheduleStaleFlushTaskForTesting(forRoot rootPath: String) {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard let slot = slots[canonical] else { return }
        slot.flushTask?.cancel()
        slot.flushGeneration &+= 1
        slot.flushTask = Task {
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func scheduleFlushIfNeeded(for slot: VolumeSlot, rootPath: String) {
        guard slot.coalescer.hasPendingWork else { return }
        guard !slot.isReconciling else { return }
        guard slot.flushTask == nil else { return }

        let debounce = slot.coalescer.currentDebounceSeconds()
        slot.flushGeneration &+= 1
        let generation = slot.flushGeneration
        let delayMs = max(0, Int((debounce * 1000.0).rounded()))

        slot.flushTask = Task { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard let self, !Task.isCancelled else { return }
            await self.processFlush(
                forRoot: rootPath,
                forceCheckpoint: false,
                scheduledGeneration: generation
            )
        }
    }

    func processFlush(
        forRoot rootPath: String,
        forceCheckpoint: Bool,
        scheduledGeneration: UInt64? = nil
    ) {
        guard let slot = slots[rootPath] else { return }
        if let expectedGeneration = scheduledGeneration {
            guard expectedGeneration == slot.flushGeneration else { return }
            let task = slot.flushTask
            slot.flushTask = nil
            if slot.isReconciling {
                task?.cancel()
                return
            }
        } else {
            slot.flushGeneration &+= 1
            slot.flushTask?.cancel()
            slot.flushTask = nil
        }

        if slot.isReconciling {
            // Keep pending events buffered; `slot.flushTask` has been cleared so `finishFlush`
            // will immediately schedule the follow-up drain once the active reconcile completes.
            return
        }

        let plan = slot.coalescer.drain()

        if plan.needsFullRescan {
            let handler = slot.onChange
            if !buildingRoots.contains(rootPath) {
                scheduleFullBuild(rootPath: rootPath, maxConcurrency: 4, onChange: handler)
            }
            return
        }

        if plan.dirtySubtrees.isEmpty && plan.dirtyDirs.isEmpty && !plan.sawHistoryDone && plan.maxEventId <= slot.index.lastEventId {
            return
        }

        slot.isReconciling = true
        let slotToken = slot.slotToken
        let snapshotCopy = slot.index
        let wasDirty = slot.isDirty
        let baseDir = baseDirectory
        let shouldCheckpointAfter = forceCheckpoint
            || plan.sawHistoryDone
            || (wasDirty && Date().timeIntervalSince(slot.lastCheckpointAt) >= 30.0)
        let executor = reconcileExecutor

        Task.detached(priority: .utility) { [weak self] in
            let outcome = await executor(
                snapshotCopy,
                plan,
                rootPath,
                wasDirty,
                shouldCheckpointAfter,
                baseDir
            )
            guard let self else { return }
            await self.finishFlush(
                forRoot: rootPath,
                expectedSlotToken: slotToken,
                outcome: outcome
            )
        }
    }

    private func finishFlush(
        forRoot rootPath: String,
        expectedSlotToken: UInt64,
        outcome: ReconcileOutcome
    ) {
        guard let slot = slots[rootPath], slot.slotToken == expectedSlotToken else { return }
        slot.index = outcome.updated
        slot.isReconciling = false
        slot.isDirty = outcome.nextDirty
        if outcome.didCheckpoint {
            slot.lastCheckpointAt = Date()
        }
        if outcome.sawHistoryDone {
            slot.isCatchingUp = false
            slot.isWatchingLive = slot.watcher?.isRunning ?? false
        }

        let statsSnapshot = slot.index.stats(
            isBuilding: slot.isBuilding,
            isCatchingUp: slot.isCatchingUp,
            isWatchingLive: slot.isWatchingLive
        )
        let handler = slot.onChange
        scheduleFlushIfNeeded(for: slot, rootPath: rootPath)

        if (outcome.didChange || outcome.sawHistoryDone), let cb = handler {
            cb(statsSnapshot)
        }
    }

    private static let defaultReconcileExecutor: ReconcileExecutor = { snapshotCopy, plan, rootPath, wasDirty, shouldCheckpointAfter, baseDir in
        var working = snapshotCopy
        var didChange = false
        var visitedLeaves: Set<String> = []

        for sub in plan.dirtySubtrees {
            if let leaf = working.coveringRolledUpLeafPath(forPath: sub) {
                if !visitedLeaves.insert(leaf).inserted { continue }
            }
            let res = working.reconcileSubtree(atPath: sub)
            if res.didChange { didChange = true }
        }
        for dir in plan.dirtyDirs {
            if let leaf = working.coveringRolledUpLeafPath(forPath: dir) {
                if !visitedLeaves.insert(leaf).inserted { continue }
            }
            let res = working.reconcileDirectory(atPath: dir)
            if res.didChange { didChange = true }
        }

        let advancedEventId = plan.maxEventId > working.lastEventId
        if advancedEventId {
            working.lastEventId = plan.maxEventId
        }

        let nextDirty = wasDirty || didChange || advancedEventId
        var didCheckpoint = false
        if nextDirty && shouldCheckpointAfter {
            let url = VolumeIndexSnapshotStore.snapshotURL(forRootPath: rootPath, baseDirectory: baseDir)
            try? working.save(to: url)
            didCheckpoint = true
        }

        if plan.dirtyDirs.count + plan.dirtySubtrees.count >= 20 {
            malloc_zone_pressure_relief(nil, 0)
        }

        return ReconcileOutcome(
            updated: working,
            didChange: didChange,
            nextDirty: didCheckpoint ? false : nextDirty,
            didCheckpoint: didCheckpoint,
            sawHistoryDone: plan.sawHistoryDone
        )
    }

    private func bestSlotKey(forPath path: String) -> String? {
        let canonical = VolumeDiskIndex.canonicalizePath(path)
        var bestKey: String?
        for (key, slot) in slots where !slot.index.isEmpty {
            guard slot.index.contains(path: canonical) else { continue }
            if let existing = bestKey {
                if key.count > existing.count { bestKey = key }
            } else {
                bestKey = key
            }
        }
        return bestKey
    }
}
