import FerroDiskIdentity
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import os

/// The app's one way to the disk index. The service indexes when it can;
/// otherwise the app does. The writer lock keeps them from doing both.
public actor DiskIndexAccess: DiskIndexReading {
    public static let shared = DiskIndexAccess()
    public static let servicePlistName = AppFolders.current.service("indexer")

    public enum Host: Sendable, Equatable { case none, app, service }

    private static let log = Logger(subsystem: "ai.helms.ferrodisk", category: "IndexAccess")
    private let paths: IndexServicePaths
    private let coordinator: DiskIndexCoordinator
    private let client: IndexServiceClient
    private let writerLock: IndexWriterLock
    private let isServiceEnabled: @Sendable () -> Bool
    private let bundledBuild: String?
    private let replaceService: @Sendable () async throws -> Void
    private var hasReplacedService = false

    public private(set) var host: Host = .none
    public private(set) var serviceStatus: IndexServiceStatus?
    private var volumes: [String] = ["/"]
    private var priority: ScanPriority = .low
    private var workers = 1
    private var onStats: DiskIndexCoordinator.StatsHandler?
    private var isStarted = false
    private var monitor: Task<Void, Never>?
    private var lastSaveRequest: Date = .distantPast
    private var loaded: [String: (modified: Date, index: VolumeDiskIndex)] = [:]

    public init(
        paths: IndexServicePaths = IndexServicePaths(),
        bundledBuild: String? = IndexServiceBuild.identifier(),
        isServiceEnabled: @escaping @Sendable () -> Bool = {
            LiveSMAppServiceBackend(plistName: DiskIndexAccess.servicePlistName).currentStatus() == .enabled
        },
        replaceService: @escaping @Sendable () async throws -> Void = {
            let backend = LiveSMAppServiceBackend(plistName: DiskIndexAccess.servicePlistName)
            try await backend.unregister()
            try backend.register()
        }
    ) {
        self.paths = paths
        self.coordinator = DiskIndexCoordinator(baseDirectory: paths.indexes)
        self.client = IndexServiceClient(paths: paths)
        self.writerLock = IndexWriterLock(url: paths.writerLock)
        self.isServiceEnabled = isServiceEnabled
        self.bundledBuild = bundledBuild
        self.replaceService = replaceService
    }

    // MARK: - Control

    public func start(
        volumes: [String], priority: ScanPriority, maxConcurrency: Int,
        onStats: @escaping DiskIndexCoordinator.StatsHandler
    ) async {
        self.volumes = volumes
        self.priority = priority
        self.workers = maxConcurrency
        self.onStats = onStats
        isStarted = true
        await refresh()
        guard monitor == nil else { return }
        monitor = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                await self?.refresh()
            }
        }
    }

    /// Decide who indexes. Repeated, because the service can start, stop or crash.
    public func refresh() async {
        serviceStatus = isServiceEnabled() ? try? await client.status() : nil
        guard isStarted else { return }
        await replaceOutdatedService()
        switch serviceStatus?.state {
        case .indexing, .paused, .waitingForApp:
            if host == .app { await coordinator.stopAll() }
            writerLock.release()
            host = .service
            await applySettingsToService()
            serviceStatus?.volumes.forEach { onStats?($0) }
        case .needsFullDiskAccess, nil:
            // A silent service may still be working. Then it holds the lock.
            guard host != .app else { return }
            guard writerLock.acquire() else {
                host = .service
                return
            }
            host = .app
            loaded = [:]
            await coordinator.setScanPriority(priority)
            for volume in volumes { await enableInApp(volume) }
        }
    }

    public func setScanPriority(_ priority: ScanPriority) async {
        self.priority = priority
        await coordinator.setScanPriority(priority)
        if host == .service { await applySettingsToService() }
    }

    public func setVolumes(_ volumes: [String]) async {
        let removed = Set(self.volumes).subtracting(volumes), added = Set(volumes).subtracting(self.volumes)
        self.volumes = volumes
        switch host {
        case .app:
            for volume in removed { await coordinator.disableVolume(rootPath: volume) }
            for volume in added { await enableInApp(volume) }
        case .service:
            await applySettingsToService()
        case .none:
            break
        }
    }

    public func rebuild(volume: String) async throws {
        switch host {
        case .service: try await client.rebuild(volume: volume)
        case .app: await coordinator.rebuildVolume(rootPath: volume, maxConcurrency: workers, onChange: onStats)
        case .none: throw SentinelIpcError.invalidResponse
        }
    }

    public func pauseService() async throws { serviceStatus = try await client.pause() }
    public func resumeService() async throws { serviceStatus = try await client.resume() }

    /// Save before quitting, then let the service take over.
    public func stop() async {
        isStarted = false
        monitor?.cancel()
        monitor = nil
        if host == .app { await coordinator.stopAll() }
        writerLock.release()
        host = .none
    }

    /// The watchdog must watch whichever coordinator runs in this process.
    public func monitorCPU() async { await SentinelIndexWatchdog.monitor(coordinator) }

    // MARK: - Queries

    public func stats(forRoot root: String) async -> VolumeIndexStats? {
        guard host == .service else { return await coordinator.stats(forRoot: root) }
        return serviceStatus?.volumes.first { $0.rootPath == root }
    }

    /// Numbers for the indexed volume that holds `path`.
    public func stats(containing path: String) async -> VolumeIndexStats? {
        guard host == .service else { return await coordinator.stats(containing: path) }
        guard let root = volume(containing: path) else { return nil }
        return serviceStatus?.volumes.first { $0.rootPath == root }
    }

    public func directChildren(atPath path: String, excludedPatterns: [String] = []) async -> IndexedDirectoryListing? {
        guard host == .service else {
            return await coordinator.directChildren(atPath: path, excludedPatterns: excludedPatterns)
        }
        return await savedIndex(covering: path)?.directChildren(atPath: path, excludedPatterns: excludedPatterns)
    }

    public func subtreeBytes(atPath path: String) async -> Int64? {
        guard host == .service else { return await coordinator.subtreeBytes(atPath: path) }
        return await savedIndex(covering: path)?.subtreeTotals(atPath: path)?.bytes
    }

    public func largeFiles(
        under path: String, minimumBytes: Int64, includeHidden: Bool = true,
        excludedPatterns: [String] = [], limit: Int = 2_000
    ) async -> [IndexedLargeFile]? {
        guard host == .service else {
            return await coordinator.largeFiles(under: path, minimumBytes: minimumBytes, includeHidden: includeHidden,
                                                excludedPatterns: excludedPatterns, limit: limit)
        }
        guard let index = await savedIndex(covering: path),
              minimumBytes >= index.config.largeFileThresholdBytes else { return nil }
        return index.largeFiles(under: path, minimumBytes: minimumBytes, includeHidden: includeHidden,
                                excludedPatterns: excludedPatterns, limit: limit)
    }

    public func duplicateSizeBuckets(
        under path: String, minimumBytes: Int64, includeHidden: Bool = true, excludedPatterns: [String] = []
    ) async -> [Int64: [IndexedDuplicateCandidate]]? {
        guard host == .service else {
            return await coordinator.duplicateSizeBuckets(under: path, minimumBytes: minimumBytes,
                                                          includeHidden: includeHidden, excludedPatterns: excludedPatterns)
        }
        guard let index = await savedIndex(covering: path),
              minimumBytes >= index.config.duplicateMinBytes else { return nil }
        return index.duplicateSizeBuckets(under: path, minimumBytes: minimumBytes, includeHidden: includeHidden,
                                          excludedPatterns: excludedPatterns)
    }

    // MARK: - Helpers

    /// macOS keeps running the old helper after an app update. Try once, so a
    /// failure cannot restart it over and over.
    private func replaceOutdatedService() async {
        guard let running = serviceStatus, let bundledBuild, running.build != bundledBuild, !hasReplacedService else { return }
        hasReplacedService = true
        do {
            try await replaceService()
            Self.log.notice("Replaced the index service after an update")
        } catch {
            Self.log.error("Could not replace the index service: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func enableInApp(_ volume: String) async {
        await coordinator.enableVolume(rootPath: volume, maxConcurrency: workers, onChange: onStats)
    }

    private func applySettingsToService() async {
        guard let current = serviceStatus?.settings else { return }
        let wanted = volumes.map(VolumeDiskIndex.canonicalizePath)
        if current.priority != priority, let status = try? await client.setPriority(priority) { serviceStatus = status }
        if current.volumes != wanted, let status = try? await client.setVolumes(wanted) { serviceStatus = status }
    }

    private func volume(containing path: String) -> String? {
        let canonical = VolumeDiskIndex.canonicalizePath(path)
        return volumes.map(VolumeDiskIndex.canonicalizePath).sorted { $0.count > $1.count }
            .first { $0 == "/" || canonical == $0 || canonical.hasPrefix($0 + "/") }
    }

    /// Results travel through the index file, not the socket: they can be large.
    private func savedIndex(covering path: String) async -> VolumeDiskIndex? {
        if Date().timeIntervalSince(lastSaveRequest) >= 10 {
            lastSaveRequest = Date()
            _ = try? await client.save()
        }
        guard let root = volume(containing: path) else { return nil }
        let file = VolumeIndexSnapshotStore.snapshotURL(forRootPath: root, baseDirectory: paths.indexes)
        guard let modified = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date else { return nil }
        if let cached = loaded[root], cached.modified == modified { return cached.index }
        guard let index = VolumeDiskIndex.load(from: file) else { return nil }
        loaded[root] = (modified, index)
        return index
    }
}
