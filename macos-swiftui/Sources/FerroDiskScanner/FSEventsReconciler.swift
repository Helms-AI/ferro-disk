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

// MARK: - Per-Directory Adaptive Cooldown Throttle

/// Tracks wall-clock reconcile durations per canonical directory/subtree and applies an adaptive
/// cooldown so gigantic frequently-mutated directories (e.g. 100k-entry `$TMPDIR` or Chromium cache)
/// do not spin CPU every 0.75s while normal fast directories (< 25 ms) continue updating immediately.
public struct HotDirectoryThrottle: Sendable {
    public struct Policy: Sendable, Equatable {
        public let fastThresholdSeconds: TimeInterval
        public let heavyThresholdSeconds: TimeInterval
        public let mediumMinCooldownSeconds: TimeInterval
        public let mediumMultiplier: Double
        public let heavyMinCooldownSeconds: TimeInterval
        public let heavyMaxCooldownSeconds: TimeInterval
        public let heavyMultiplier: Double
        public let maxTrackedDirectories: Int

        public init(
            fastThresholdSeconds: TimeInterval = 0.025,
            heavyThresholdSeconds: TimeInterval = 0.100,
            mediumMinCooldownSeconds: TimeInterval = 15.0,
            mediumMultiplier: Double = 100.0,
            heavyMinCooldownSeconds: TimeInterval = 60.0,
            heavyMaxCooldownSeconds: TimeInterval = 300.0,
            heavyMultiplier: Double = 150.0,
            maxTrackedDirectories: Int = 4_096
        ) {
            self.fastThresholdSeconds = max(0, fastThresholdSeconds)
            self.heavyThresholdSeconds = max(self.fastThresholdSeconds, heavyThresholdSeconds)
            self.mediumMinCooldownSeconds = max(0, mediumMinCooldownSeconds)
            self.mediumMultiplier = max(0, mediumMultiplier)
            self.heavyMinCooldownSeconds = max(0, heavyMinCooldownSeconds)
            self.heavyMaxCooldownSeconds = max(self.heavyMinCooldownSeconds, heavyMaxCooldownSeconds)
            self.heavyMultiplier = max(0, heavyMultiplier)
            self.maxTrackedDirectories = max(1, maxTrackedDirectories)
        }

        public static let `default` = Policy()

        public func cooldownSeconds(forDuration duration: TimeInterval) -> TimeInterval {
            guard duration >= fastThresholdSeconds else {
                return 0.0
            }
            if duration >= heavyThresholdSeconds {
                let scaled = max(heavyMinCooldownSeconds, duration * heavyMultiplier)
                return min(heavyMaxCooldownSeconds, scaled)
            }
            let scaled = max(mediumMinCooldownSeconds, duration * mediumMultiplier)
            return min(heavyMaxCooldownSeconds, scaled)
        }
    }

    public let policy: Policy
    private var directoryCooldowns: [String: CFAbsoluteTime] = [:]
    private var subtreeCooldowns: [String: CFAbsoluteTime] = [:]

    public init(policy: Policy = .default) {
        self.policy = policy
    }

    public var isEmpty: Bool {
        directoryCooldowns.isEmpty && subtreeCooldowns.isEmpty
    }

    public var trackedCount: Int {
        directoryCooldowns.count + subtreeCooldowns.count
    }

    public func activeCount(now: CFAbsoluteTime) -> Int {
        var count = 0
        for eligibleAt in directoryCooldowns.values where eligibleAt > now {
            count += 1
        }
        for eligibleAt in subtreeCooldowns.values where eligibleAt > now {
            count += 1
        }
        return count
    }

    @discardableResult
    public mutating func record(
        duration: TimeInterval,
        forPath path: String,
        isSubtree: Bool = false,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) -> TimeInterval {
        let cooldown = policy.cooldownSeconds(forDuration: duration)
        guard cooldown > 0 else {
            if isSubtree {
                subtreeCooldowns.removeValue(forKey: path)
            } else {
                directoryCooldowns.removeValue(forKey: path)
            }
            return 0.0
        }

        let nextEligibleAt = now + cooldown
        if isSubtree {
            let existing = subtreeCooldowns[path] ?? 0
            subtreeCooldowns[path] = max(existing, nextEligibleAt)
        } else {
            let existing = directoryCooldowns[path] ?? 0
            directoryCooldowns[path] = max(existing, nextEligibleAt)
        }
        evictIfNeeded(now: now)
        return cooldown
    }

    public func nextEligibleAt(
        forPath path: String,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) -> CFAbsoluteTime? {
        var latestEligible: CFAbsoluteTime?
        if let dirEligible = directoryCooldowns[path], dirEligible > now {
            latestEligible = dirEligible
        }
        if !subtreeCooldowns.isEmpty {
            if let exactSub = subtreeCooldowns[path], exactSub > now {
                latestEligible = max(latestEligible ?? 0, exactSub)
            }
            var cursor = path
            while cursor.count > 1 {
                guard let slash = cursor.lastIndex(of: "/") else { break }
                if slash == cursor.startIndex {
                    if let rootEligible = subtreeCooldowns["/"], rootEligible > now {
                        latestEligible = max(latestEligible ?? 0, rootEligible)
                    }
                    break
                }
                cursor = String(cursor[..<slash])
                if let ancEligible = subtreeCooldowns[cursor], ancEligible > now {
                    latestEligible = max(latestEligible ?? 0, ancEligible)
                }
            }
        }
        return latestEligible
    }

    public mutating func pruneExpired(now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        if !directoryCooldowns.isEmpty {
            directoryCooldowns = directoryCooldowns.filter { $0.value > now }
        }
        if !subtreeCooldowns.isEmpty {
            subtreeCooldowns = subtreeCooldowns.filter { $0.value > now }
        }
    }

    private mutating func evictIfNeeded(now: CFAbsoluteTime) {
        guard trackedCount > policy.maxTrackedDirectories else { return }
        pruneExpired(now: now)
        guard trackedCount > policy.maxTrackedDirectories else { return }

        let excess = trackedCount - policy.maxTrackedDirectories
        var combined: [(path: String, isSubtree: Bool, eligibleAt: CFAbsoluteTime)] = []
        combined.reserveCapacity(trackedCount)
        for (path, eligibleAt) in directoryCooldowns {
            combined.append((path, false, eligibleAt))
        }
        for (path, eligibleAt) in subtreeCooldowns {
            combined.append((path, true, eligibleAt))
        }
        combined.sort { $0.eligibleAt < $1.eligibleAt }
        for idx in 0..<min(excess, combined.count) {
            let victim = combined[idx]
            if victim.isSubtree {
                subtreeCooldowns.removeValue(forKey: victim.path)
            } else {
                directoryCooldowns.removeValue(forKey: victim.path)
            }
        }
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

    public func nextFlushDelay(
        now: CFAbsoluteTime,
        throttle: HotDirectoryThrottle
    ) -> TimeInterval? {
        guard hasPendingWork else { return nil }
        let debounce = currentDebounceSeconds()
        if needsFullRescan || sawHistoryDone || throttle.isEmpty {
            return debounce
        }

        var earliestEligible: CFAbsoluteTime?
        for sub in dirtySubtrees {
            if let eligibleAt = throttle.nextEligibleAt(forPath: sub, now: now) {
                earliestEligible = min(earliestEligible ?? eligibleAt, eligibleAt)
            } else {
                return debounce
            }
        }
        for dir in dirtyDirs {
            if let eligibleAt = throttle.nextEligibleAt(forPath: dir, now: now) {
                earliestEligible = min(earliestEligible ?? eligibleAt, eligibleAt)
            } else {
                return debounce
            }
        }

        if let earliestEligible {
            return max(0.05, earliestEligible - now)
        }
        return debounce
    }

    public mutating func drain() -> FlushPlan {
        drain(now: CFAbsoluteTimeGetCurrent(), throttle: nil)
    }

    public mutating func drain(
        now: CFAbsoluteTime,
        throttle: HotDirectoryThrottle?
    ) -> FlushPlan {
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

        let readySubtreesRaw: [String]
        var deferredSubtrees: Set<String> = []
        let readyDirsRaw: [String]
        var deferredDirs: Set<String> = []

        if let throttle, !throttle.isEmpty {
            var readySub: [String] = []
            for sub in dirtySubtrees {
                if throttle.nextEligibleAt(forPath: sub, now: now) != nil {
                    deferredSubtrees.insert(sub)
                } else {
                    readySub.append(sub)
                }
            }
            readySubtreesRaw = readySub

            var readyDir: [String] = []
            for dir in dirtyDirs {
                if throttle.nextEligibleAt(forPath: dir, now: now) != nil {
                    deferredDirs.insert(dir)
                } else {
                    readyDir.append(dir)
                }
            }
            readyDirsRaw = readyDir
        } else {
            readySubtreesRaw = Array(dirtySubtrees)
            readyDirsRaw = Array(dirtyDirs)
        }

        let subtrees = readySubtreesRaw.sorted { $0.count < $1.count }
        var collapsedSubtrees: [String] = []
        for candidate in subtrees {
            let covered = collapsedSubtrees.contains { root in
                root == "/" || candidate == root || candidate.hasPrefix(root + "/")
            }
            if !covered {
                collapsedSubtrees.append(candidate)
            }
        }

        let filteredDirs = readyDirsRaw.filter { dir in
            !collapsedSubtrees.contains { root in
                root == "/" || dir == root || dir.hasPrefix(root + "/")
            }
        }.sorted()

        if !collapsedSubtrees.isEmpty {
            if !deferredSubtrees.isEmpty {
                deferredSubtrees = deferredSubtrees.filter { sub in
                    !collapsedSubtrees.contains { root in
                        root == "/" || sub == root || sub.hasPrefix(root + "/")
                    }
                }
            }
            if !deferredDirs.isEmpty {
                deferredDirs = deferredDirs.filter { dir in
                    !collapsedSubtrees.contains { root in
                        root == "/" || dir == root || dir.hasPrefix(root + "/")
                    }
                }
            }
        }

        let hasDeferred = !deferredDirs.isEmpty || !deferredSubtrees.isEmpty
        if hasDeferred {
            dirtyDirs = deferredDirs
            dirtySubtrees = deferredSubtrees
        } else {
            dirtyDirs.removeAll(keepingCapacity: dirtyDirs.capacity <= 512)
            dirtySubtrees.removeAll(keepingCapacity: dirtySubtrees.capacity <= 512)
        }

        let plan = FlushPlan(
            dirtyDirs: filteredDirs,
            dirtySubtrees: collapsedSubtrees,
            maxEventId: hasDeferred ? 0 : maxEventId,
            sawHistoryDone: sawHistoryDone,
            needsFullRescan: false
        )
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
        let directoryDurations: [String: TimeInterval]
        let subtreeDurations: [String: TimeInterval]

        init(
            updated: VolumeDiskIndex,
            didChange: Bool,
            nextDirty: Bool,
            didCheckpoint: Bool,
            sawHistoryDone: Bool,
            directoryDurations: [String: TimeInterval] = [:],
            subtreeDurations: [String: TimeInterval] = [:]
        ) {
            self.updated = updated
            self.didChange = didChange
            self.nextDirty = nextDirty
            self.didCheckpoint = didCheckpoint
            self.sawHistoryDone = sawHistoryDone
            self.directoryDurations = directoryDurations
            self.subtreeDurations = subtreeDurations
        }
    }

    typealias ReconcileExecutor = @Sendable (
        VolumeDiskIndex,
        AdaptiveBurstCoalescer.FlushPlan,
        String,
        Bool,
        Bool,
        URL
    ) async -> ReconcileOutcome

    typealias FullBuildExecutor = @Sendable (
        String,
        VolumeIndexConfig,
        Int,
        @escaping @Sendable () -> Bool,
        (@Sendable (VolumeIndexBuildProgress) -> Void)?
    ) async -> VolumeDiskIndex?

    typealias ClockProvider = @Sendable () -> CFAbsoluteTime

    struct SlotDiagnostics: Sendable, Equatable {
        let isReconciling: Bool
        let isBuilding: Bool
        let isWatcherActive: Bool
        let isRelayActive: Bool
        let hasFlushTask: Bool
        let flushGeneration: UInt64
        let scheduledFlushDeadline: CFAbsoluteTime?
        let pendingDirtyPathCount: Int
        let cooledDirectoryCount: Int
        let isFullRescanPending: Bool
        let latestEventId: UInt64
    }

    /// Reference-backed actor-isolated slot so mutating `coalescer` on every FSEvents batch
    /// keeps `Set` storage uniquely referenced ($O(1)$ inserts, zero copy-on-write thrash).
    private final class VolumeSlot {
        let slotToken: UInt64
        var index: VolumeDiskIndex
        var coalescer: AdaptiveBurstCoalescer
        var throttle: HotDirectoryThrottle
        var watcher: FSEventsWatcher?
        var batchRelay: FSEventsBatchRelay?
        var flushTask: Task<Void, Never>?
        var flushGeneration: UInt64
        var scheduledFlushDeadline: CFAbsoluteTime?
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
            throttle: HotDirectoryThrottle,
            watcher: FSEventsWatcher?,
            batchRelay: FSEventsBatchRelay?,
            flushTask: Task<Void, Never>?,
            flushGeneration: UInt64 = 0,
            scheduledFlushDeadline: CFAbsoluteTime? = nil,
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
            self.throttle = throttle
            self.watcher = watcher
            self.batchRelay = batchRelay
            self.flushTask = flushTask
            self.flushGeneration = flushGeneration
            self.scheduledFlushDeadline = scheduledFlushDeadline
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
            scheduledFlushDeadline = nil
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
    private let throttlePolicy: HotDirectoryThrottle.Policy
    private let startLiveWatcher: Bool
    private let nowProvider: ClockProvider
    private let reconcileExecutor: ReconcileExecutor
    private let fullBuildExecutor: FullBuildExecutor
    private var slots: [String: VolumeSlot] = [:]
    private var nextSlotToken: UInt64 = 1
    private var buildingRoots: Set<String> = []
    private var buildTasks: [String: Task<Void, Never>] = [:]

    public init(
        baseDirectory: URL? = nil,
        config: VolumeIndexConfig = .default,
        coalescerConfiguration: AdaptiveBurstCoalescer.Configuration = .default,
        throttlePolicy: HotDirectoryThrottle.Policy = .default
    ) {
        self.baseDirectory = baseDirectory ?? VolumeIndexSnapshotStore.defaultDirectoryURL()
        self.config = config
        self.coalescerConfiguration = coalescerConfiguration
        self.throttlePolicy = throttlePolicy
        self.startLiveWatcher = true
        self.nowProvider = { CFAbsoluteTimeGetCurrent() }
        self.reconcileExecutor = Self.defaultReconcileExecutor
        self.fullBuildExecutor = Self.defaultFullBuildExecutor
    }

    init(
        baseDirectory: URL? = nil,
        config: VolumeIndexConfig = .default,
        coalescerConfiguration: AdaptiveBurstCoalescer.Configuration = .default,
        throttlePolicy: HotDirectoryThrottle.Policy = .default,
        startLiveWatcher: Bool,
        nowProvider: @escaping ClockProvider = { CFAbsoluteTimeGetCurrent() },
        reconcileExecutor: ReconcileExecutor? = nil,
        fullBuildExecutor: FullBuildExecutor? = nil
    ) {
        self.baseDirectory = baseDirectory ?? VolumeIndexSnapshotStore.defaultDirectoryURL()
        self.config = config
        self.coalescerConfiguration = coalescerConfiguration
        self.throttlePolicy = throttlePolicy
        self.startLiveWatcher = startLiveWatcher
        self.nowProvider = nowProvider
        self.reconcileExecutor = reconcileExecutor ?? Self.defaultReconcileExecutor
        self.fullBuildExecutor = fullBuildExecutor ?? Self.defaultFullBuildExecutor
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
                throttle: HotDirectoryThrottle(policy: throttlePolicy),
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
            existing.isWatchingLive = false
            existing.onChange = onChange ?? existing.onChange
            existing.teardown()
            if let cb = existing.onChange {
                cb(existing.index.stats(isBuilding: true, isCatchingUp: existing.isCatchingUp, isWatchingLive: false))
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
        let buildExecutor = fullBuildExecutor
        buildTasks[rootPath] = Task { [weak self] in
            let built = await Task.detached(priority: .utility) { () -> VolumeDiskIndex? in
                let idx = await buildExecutor(
                    rootPath,
                    cfg,
                    maxConcurrency,
                    { Task.isCancelled },
                    progressCb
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
                if existing.watcher == nil && existing.batchRelay == nil {
                    let (watcher, relay) = makeWatcherAndRelay(
                        rootPath: rootPath,
                        sinceWhen: existing.index.lastEventId
                    )
                    existing.watcher = watcher
                    existing.batchRelay = relay
                    existing.isWatchingLive = watcher?.isRunning ?? false
                }
            }
            return
        }

        let previousHandler = slots[rootPath]?.onChange
        var carriedThrottle = slots[rootPath]?.throttle ?? HotDirectoryThrottle(policy: throttlePolicy)
        carriedThrottle.pruneExpired(now: nowProvider())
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
            throttle: carriedThrottle,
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
        guard let slot = slots[rootPath], !slot.isBuilding else { return }
        let now = nowProvider()
        for batch in batches {
            slot.coalescer.ingest(batch, now: now)
        }
        scheduleFlushIfNeeded(for: slot, rootPath: rootPath, now: now)
    }

    func slotDiagnostics(forRoot rootPath: String) -> SlotDiagnostics? {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard let slot = slots[canonical] else { return nil }
        let now = nowProvider()
        return SlotDiagnostics(
            isReconciling: slot.isReconciling,
            isBuilding: slot.isBuilding,
            isWatcherActive: slot.watcher?.isRunning ?? false,
            isRelayActive: slot.batchRelay != nil,
            hasFlushTask: slot.flushTask != nil,
            flushGeneration: slot.flushGeneration,
            scheduledFlushDeadline: slot.scheduledFlushDeadline,
            pendingDirtyPathCount: slot.coalescer.pendingDirtyPathCount,
            cooledDirectoryCount: slot.throttle.activeCount(now: now),
            isFullRescanPending: slot.coalescer.isFullRescanPending,
            latestEventId: slot.coalescer.latestEventId
        )
    }

    func scheduleStaleFlushTaskForTesting(forRoot rootPath: String) {
        let canonical = VolumeDiskIndex.canonicalizePath(rootPath)
        guard let slot = slots[canonical] else { return }
        slot.flushTask?.cancel()
        slot.flushGeneration &+= 1
        slot.scheduledFlushDeadline = nowProvider() + 60.0
        slot.flushTask = Task {
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func scheduleFlushIfNeeded(
        for slot: VolumeSlot,
        rootPath: String,
        now: CFAbsoluteTime
    ) {
        guard !slot.isBuilding else { return }
        guard slot.coalescer.hasPendingWork else { return }
        guard !slot.isReconciling else { return }

        let debounce = slot.coalescer.currentDebounceSeconds()
        if slot.flushTask != nil,
           let existingDeadline = slot.scheduledFlushDeadline,
           existingDeadline <= now + debounce + 0.05 {
            return
        }

        guard let desiredDelay = slot.coalescer.nextFlushDelay(now: now, throttle: slot.throttle) else {
            return
        }
        let clampedDelay = min(max(desiredDelay, 0.0), 3_600.0)
        let desiredDeadline = now + clampedDelay

        if slot.flushTask != nil {
            if let existingDeadline = slot.scheduledFlushDeadline,
               desiredDeadline + 0.05 >= existingDeadline {
                return
            }
            slot.flushTask?.cancel()
            slot.flushTask = nil
            slot.scheduledFlushDeadline = nil
        }

        slot.flushGeneration &+= 1
        let generation = slot.flushGeneration
        let delayMs = max(0, Int((clampedDelay * 1000.0).rounded()))
        slot.scheduledFlushDeadline = desiredDeadline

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
        guard let slot = slots[rootPath], !slot.isBuilding else { return }
        if let expectedGeneration = scheduledGeneration {
            guard expectedGeneration == slot.flushGeneration else { return }
            let task = slot.flushTask
            slot.flushTask = nil
            slot.scheduledFlushDeadline = nil
            if slot.isReconciling {
                task?.cancel()
                return
            }
        } else {
            slot.flushGeneration &+= 1
            slot.flushTask?.cancel()
            slot.flushTask = nil
            slot.scheduledFlushDeadline = nil
        }

        if slot.isReconciling {
            // Keep pending events buffered; `slot.flushTask` has been cleared so `finishFlush`
            // will immediately schedule the follow-up drain once the active reconcile completes.
            return
        }

        let now = nowProvider()
        slot.throttle.pruneExpired(now: now)
        let plan = slot.coalescer.drain(now: now, throttle: slot.throttle)

        if plan.needsFullRescan {
            let handler = slot.onChange
            if !buildingRoots.contains(rootPath) {
                scheduleFullBuild(rootPath: rootPath, maxConcurrency: 4, onChange: handler)
            }
            return
        }

        if plan.dirtySubtrees.isEmpty && plan.dirtyDirs.isEmpty && !plan.sawHistoryDone && plan.maxEventId <= slot.index.lastEventId {
            // Deferred cooled-down paths may still remain buffered; re-arm timer for earliest expiry.
            scheduleFlushIfNeeded(for: slot, rootPath: rootPath, now: now)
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
        let now = nowProvider()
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

        for (dirPath, duration) in outcome.directoryDurations {
            _ = slot.throttle.record(duration: duration, forPath: dirPath, isSubtree: false, now: now)
        }
        for (subPath, duration) in outcome.subtreeDurations {
            _ = slot.throttle.record(duration: duration, forPath: subPath, isSubtree: true, now: now)
        }
        slot.throttle.pruneExpired(now: now)

        let statsSnapshot = slot.index.stats(
            isBuilding: slot.isBuilding,
            isCatchingUp: slot.isCatchingUp,
            isWatchingLive: slot.isWatchingLive
        )
        let handler = slot.onChange
        scheduleFlushIfNeeded(for: slot, rootPath: rootPath, now: now)

        if (outcome.didChange || outcome.sawHistoryDone), let cb = handler {
            cb(statsSnapshot)
        }
    }

    private static let defaultFullBuildExecutor: FullBuildExecutor = { rootPath, cfg, maxConcurrency, isCancelled, onProgress in
        VolumeDiskIndex.buildFull(
            rootPath: rootPath,
            config: cfg,
            maxConcurrency: maxConcurrency,
            isCancelled: isCancelled,
            onProgress: onProgress
        )
    }

    private static let defaultReconcileExecutor: ReconcileExecutor = { snapshotCopy, plan, rootPath, wasDirty, shouldCheckpointAfter, baseDir in
        var working = snapshotCopy
        var didChange = false
        var visitedLeaves: Set<String> = []
        var directoryDurations: [String: TimeInterval] = [:]
        var subtreeDurations: [String: TimeInterval] = [:]

        for sub in plan.dirtySubtrees {
            let leaf = working.coveringRolledUpLeafPath(forPath: sub)
            if let leaf, !visitedLeaves.insert(leaf).inserted { continue }
            let startedAt = CFAbsoluteTimeGetCurrent()
            let res = working.reconcileSubtree(atPath: sub)
            let elapsed = max(0, CFAbsoluteTimeGetCurrent() - startedAt)
            if res.didChange { didChange = true }
            let throttleKey = leaf ?? sub
            if elapsed > (subtreeDurations[throttleKey] ?? -1) {
                subtreeDurations[throttleKey] = elapsed
            }
        }
        for dir in plan.dirtyDirs {
            let leaf = working.coveringRolledUpLeafPath(forPath: dir)
            if let leaf, !visitedLeaves.insert(leaf).inserted { continue }
            let startedAt = CFAbsoluteTimeGetCurrent()
            let res = working.reconcileDirectory(atPath: dir)
            let elapsed = max(0, CFAbsoluteTimeGetCurrent() - startedAt)
            if res.didChange { didChange = true }
            if let leaf {
                if elapsed > (subtreeDurations[leaf] ?? -1) {
                    subtreeDurations[leaf] = elapsed
                }
            } else if elapsed > (directoryDurations[dir] ?? -1) {
                directoryDurations[dir] = elapsed
            }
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
            sawHistoryDone: plan.sawHistoryDone,
            directoryDurations: directoryDurations,
            subtreeDurations: subtreeDurations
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
