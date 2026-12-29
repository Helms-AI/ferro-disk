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

// MARK: - Adaptive Burst Coalescer

/// Collapses directory bursts (e.g. `cargo build` or `pnpm install`) and deduplicates nested
/// paths so incremental reconciliation never contends with foreground apps.
public struct AdaptiveBurstCoalescer: Sendable {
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

    public let normalDebounceSeconds: TimeInterval
    public let burstDebounceSeconds: TimeInterval
    public let burstThresholdPerTwoSeconds: Int

    public init(
        normalDebounceSeconds: TimeInterval = 0.75,
        burstDebounceSeconds: TimeInterval = 3.0,
        burstThresholdPerTwoSeconds: Int = 200
    ) {
        self.normalDebounceSeconds = normalDebounceSeconds
        self.burstDebounceSeconds = burstDebounceSeconds
        self.burstThresholdPerTwoSeconds = burstThresholdPerTwoSeconds
    }

    public var hasPendingWork: Bool {
        !dirtyDirs.isEmpty || !dirtySubtrees.isEmpty || sawHistoryDone || needsFullRescan
    }

    public mutating func ingest(_ batch: FSEventsBatch, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) {
        eventTimestamps.append(now)
        let cutoff = now - 2.0
        if eventTimestamps.count > 1_024 || (eventTimestamps.first ?? now) < cutoff {
            eventTimestamps.removeAll { $0 < cutoff }
        }

        for idx in 0..<batch.paths.count {
            let path = VolumeDiskIndex.canonicalizePath(batch.paths[idx])
            let flag = batch.flags[idx]
            let evId = batch.eventIds[idx]

            if evId > maxEventId {
                maxEventId = evId
            }

            if (flag & UInt32(kFSEventStreamEventFlagHistoryDone)) != 0 {
                sawHistoryDone = true
                continue
            }

            if (flag & UInt32(kFSEventStreamEventFlagEventIdsWrapped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagKernelDropped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagUserDropped)) != 0
                || (flag & UInt32(kFSEventStreamEventFlagRootChanged)) != 0 {
                needsFullRescan = true
                continue
            }

            if (flag & UInt32(kFSEventStreamEventFlagMustScanSubDirs)) != 0 {
                dirtySubtrees.insert(path)
            } else {
                dirtyDirs.insert(path)
            }
        }
    }

    public func currentDebounceSeconds() -> TimeInterval {
        if eventTimestamps.count >= burstThresholdPerTwoSeconds {
            return burstDebounceSeconds
        }
        return normalDebounceSeconds
    }

    public mutating func drain() -> FlushPlan {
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
            needsFullRescan: needsFullRescan
        )
        dirtyDirs.removeAll(keepingCapacity: true)
        dirtySubtrees.removeAll(keepingCapacity: true)
        sawHistoryDone = false
        needsFullRescan = false
        return plan
    }
}

// MARK: - Unified Per-Volume Disk Index Coordinator

/// Manages zero-daemon live `VolumeDiskIndex` instances backed by `FSEvents` journal replay
/// and atomic binary checkpoints (`index.ferroidx`).
public actor DiskIndexCoordinator {
    public static let shared = DiskIndexCoordinator()

    public typealias StatsHandler = @Sendable (VolumeIndexStats) -> Void

    private struct VolumeSlot {
        var index: VolumeDiskIndex
        var coalescer: AdaptiveBurstCoalescer
        var watcher: FSEventsWatcher?
        var flushTask: Task<Void, Never>?
        var isDirty: Bool
        var lastCheckpointAt: Date
        var isCatchingUp: Bool
        var isWatchingLive: Bool
        var isBuilding: Bool
        var isReconciling: Bool
        var onChange: StatsHandler?
    }

    private let baseDirectory: URL
    private let config: VolumeIndexConfig
    private var slots: [String: VolumeSlot] = [:]
    private var buildingRoots: Set<String> = []
    private var buildTasks: [String: Task<Void, Never>] = [:]

    public init(
        baseDirectory: URL? = nil,
        config: VolumeIndexConfig = .default
    ) {
        self.baseDirectory = baseDirectory ?? VolumeIndexSnapshotStore.defaultDirectoryURL()
        self.config = config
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
        if var existing = slots[canonical] {
            existing.onChange = onChange
            slots[canonical] = existing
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
            var slot = VolumeSlot(
                index: loaded,
                coalescer: AdaptiveBurstCoalescer(),
                watcher: nil,
                flushTask: nil,
                isDirty: false,
                lastCheckpointAt: Date(),
                isCatchingUp: true,
                isWatchingLive: false,
                isBuilding: false,
                isReconciling: false,
                onChange: onChange
            )
            slot.watcher = makeWatcher(rootPath: canonical, sinceWhen: loaded.lastEventId)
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
        slot.flushTask?.cancel()
        slot.watcher?.stop()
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
        for (root, var slot) in slots where slot.isDirty {
            let url = VolumeIndexSnapshotStore.snapshotURL(forRootPath: root, baseDirectory: baseDirectory)
            try? slot.index.save(to: url)
            slot.isDirty = false
            slot.lastCheckpointAt = Date()
            slots[root] = slot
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

    private func scheduleFullBuild(
        rootPath: String,
        maxConcurrency: Int,
        onChange: StatsHandler?
    ) {
        buildingRoots.insert(rootPath)
        if var existing = slots[rootPath] {
            existing.isBuilding = true
            existing.onChange = onChange ?? existing.onChange
            slots[rootPath] = existing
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
            if var existing = slots[rootPath] {
                existing.isBuilding = false
                slots[rootPath] = existing
            }
            return
        }

        if let prev = slots[rootPath] {
            prev.flushTask?.cancel()
            prev.watcher?.stop()
        }

        let handler = onChange ?? slots[rootPath]?.onChange
        let watcher = makeWatcher(rootPath: rootPath, sinceWhen: built.lastEventId)
        slots[rootPath] = VolumeSlot(
            index: built,
            coalescer: AdaptiveBurstCoalescer(),
            watcher: watcher,
            flushTask: nil,
            isDirty: false,
            lastCheckpointAt: Date(),
            isCatchingUp: false,
            isWatchingLive: watcher.isRunning,
            isBuilding: false,
            isReconciling: false,
            onChange: handler
        )
        if let cb = handler {
            cb(built.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: watcher.isRunning))
        }
    }

    private func makeWatcher(rootPath: String, sinceWhen: UInt64) -> FSEventsWatcher {
        FSEventsWatcher(rootPath: rootPath, sinceWhen: sinceWhen, latencySeconds: 0.75) { [weak self] batch in
            guard let self else { return }
            Task {
                await self.ingestBatch(batch, forRoot: rootPath)
            }
        }
    }

    private func ingestBatch(_ batch: FSEventsBatch, forRoot rootPath: String) {
        guard var slot = slots[rootPath] else { return }
        slot.coalescer.ingest(batch)
        let debounce = slot.coalescer.currentDebounceSeconds()
        if slot.flushTask == nil {
            slot.flushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(debounce * 1000)))
                guard let self, !Task.isCancelled else { return }
                await self.processFlush(forRoot: rootPath, forceCheckpoint: false)
            }
        }
        slots[rootPath] = slot
    }

    private func processFlush(forRoot rootPath: String, forceCheckpoint: Bool) {
        guard var slot = slots[rootPath] else { return }
        if slot.isReconciling {
            // Keep pending events buffered; finishFlush will immediately schedule the next batch.
            return
        }
        slot.flushTask?.cancel()
        slot.flushTask = nil
        let plan = slot.coalescer.drain()

        if plan.needsFullRescan {
            let handler = slot.onChange
            slots[rootPath] = slot
            if !buildingRoots.contains(rootPath) {
                scheduleFullBuild(rootPath: rootPath, maxConcurrency: 4, onChange: handler)
            }
            return
        }

        if plan.dirtySubtrees.isEmpty && plan.dirtyDirs.isEmpty && !plan.sawHistoryDone && plan.maxEventId <= slot.index.lastEventId {
            slots[rootPath] = slot
            return
        }

        slot.isReconciling = true
        let snapshotCopy = slot.index
        let wasDirty = slot.isDirty
        let baseDir = baseDirectory
        let shouldCheckpointAfter = forceCheckpoint
            || plan.sawHistoryDone
            || (wasDirty && Date().timeIntervalSince(slot.lastCheckpointAt) >= 30.0)
        slots[rootPath] = slot

        Task.detached(priority: .utility) { [weak self] in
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

            guard let self else { return }
            await self.finishFlush(
                forRoot: rootPath,
                updated: working,
                didChange: didChange,
                nextDirty: didCheckpoint ? false : nextDirty,
                didCheckpoint: didCheckpoint,
                sawHistoryDone: plan.sawHistoryDone
            )
        }
    }

    private func finishFlush(
        forRoot rootPath: String,
        updated: VolumeDiskIndex,
        didChange: Bool,
        nextDirty: Bool,
        didCheckpoint: Bool,
        sawHistoryDone: Bool
    ) {
        guard var slot = slots[rootPath] else { return }
        slot.index = updated
        slot.isReconciling = false
        slot.isDirty = nextDirty
        if didCheckpoint {
            slot.lastCheckpointAt = Date()
        }
        if sawHistoryDone {
            slot.isCatchingUp = false
            slot.isWatchingLive = slot.watcher?.isRunning ?? false
        }

        let statsSnapshot = slot.index.stats(
            isBuilding: slot.isBuilding,
            isCatchingUp: slot.isCatchingUp,
            isWatchingLive: slot.isWatchingLive
        )
        let handler = slot.onChange
        let morePending = slot.coalescer.hasPendingWork
        if morePending && slot.flushTask == nil {
            let debounce = slot.coalescer.currentDebounceSeconds()
            slot.flushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(debounce * 1000)))
                guard let self, !Task.isCancelled else { return }
                await self.processFlush(forRoot: rootPath, forceCheckpoint: false)
            }
        }
        slots[rootPath] = slot

        if (didChange || sawHistoryDone), let cb = handler {
            cb(statsSnapshot)
        }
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
