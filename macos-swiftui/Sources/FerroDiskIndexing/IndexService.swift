import Darwin
import FerroDiskIdentity
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import os

/// Runs the disk index in its own process and answers control requests.
public actor IndexService {
    public static let version = BuildIdentity.version
    private static let log = Logger(subsystem: "ai.helms.ferrodisk", category: "IndexService")

    private let paths: IndexServicePaths
    private let coordinator: DiskIndexCoordinator
    private let writerLock: IndexWriterLock
    private let hasFullDiskAccess: @Sendable () -> Bool
    private let accessRetrySeconds: TimeInterval
    private let startedAt = Date()
    private var settings: IndexServiceSettings
    private var state: IndexServiceState = .waitingForApp
    private let build: String?
    private var activeVolumes: Set<String> = []
    private let latest = LatestStats()
    private var needsApply = false
    private var applying: Task<Void, Never>?

    public init(
        paths: IndexServicePaths = IndexServicePaths(),
        coordinator: DiskIndexCoordinator? = nil,
        build: String? = nil,
        accessRetrySeconds: TimeInterval = 60,
        hasFullDiskAccess: @escaping @Sendable () -> Bool = { FerroSafetyPolicy.hasFullDiskAccess() }
    ) {
        self.paths = paths
        self.build = build
        self.coordinator = coordinator ?? DiskIndexCoordinator(baseDirectory: paths.indexes)
        self.writerLock = IndexWriterLock(url: paths.writerLock)
        self.accessRetrySeconds = accessRetrySeconds
        self.hasFullDiskAccess = hasFullDiskAccess
        self.settings = (try? Data(contentsOf: paths.settings))
            .flatMap { try? JSONDecoder().decode(IndexServiceSettings.self, from: $0) } ?? IndexServiceSettings()
    }

    /// Bring the work in line with the settings, access and lock. Safe to repeat.
    public func refresh() async {
        decideState()
        await applyState().value
    }

    private func decideState() {
        let next: IndexServiceState
        if settings.isPaused {
            next = .paused
        } else if !hasFullDiskAccess() {
            next = .needsFullDiskAccess
        } else if !writerLock.acquire() {
            next = .waitingForApp
        } else {
            next = .indexing
        }
        guard next != state else { return }
        Self.log.notice("Index service: \(next.rawValue, privacy: .public)")
        state = next
    }

    /// The index can be busy for a while, so this runs apart from requests, one
    /// pass at a time.
    @discardableResult
    private func applyState() -> Task<Void, Never> {
        needsApply = true
        if let applying { return applying }
        let task = Task {
            while needsApply {
                needsApply = false
                await applyOnce()
            }
            applying = nil
        }
        applying = task
        return task
    }

    private func applyOnce() async {
        guard state == .indexing else {
            await stopIndexing()
            // While paused, keep the lock so the app does not index instead.
            switch state {
            case .paused: _ = writerLock.acquire()
            case .needsFullDiskAccess, .waitingForApp: writerLock.release()
            case .indexing: break
            }
            return
        }
        await coordinator.setScanPriority(settings.priority)
        let wanted = Set(settings.volumes.filter { FileManager.default.fileExists(atPath: $0) })
        for volume in activeVolumes.subtracting(wanted) {
            await coordinator.disableVolume(rootPath: volume)
            latest.remove(volume)
        }
        for volume in wanted.subtracting(activeVolumes) {
            await coordinator.enableVolume(rootPath: volume, maxConcurrency: workers) { [latest] in latest.store($0) }
        }
        activeVolumes = wanted
    }

    /// Ends when cancelled, or after a while without Full Disk Access. macOS may
    /// apply new access only to a new process, so the helper then starts again.
    public func run() async {
        let watchdog = Task.detached(priority: .background) { [coordinator] in
            await SentinelIndexWatchdog.monitor(coordinator)
        }
        defer { watchdog.cancel() }
        var blockedSince: Date?
        while !Task.isCancelled {
            await refresh()
            if state == .needsFullDiskAccess {
                let since = blockedSince ?? Date()
                blockedSince = since
                if Date().timeIntervalSince(since) >= accessRetrySeconds { return }
            } else {
                blockedSince = nil
            }
            try? await Task.sleep(for: .seconds(min(3, accessRetrySeconds)))
        }
    }

    public func shutDown() async {
        needsApply = false
        await applying?.value
        await stopIndexing()
        writerLock.release()
    }

    public func handle(_ request: SentinelIpcRequest) async -> SentinelIpcResponse {
        guard let method = IndexServiceMethod(rawValue: request.method) else {
            return .error(id: request.id, code: -32601, message: "Unknown method '\(request.method)'")
        }
        do {
            try await perform(method, parameters: request.params ?? [:])
            return .success(id: request.id, encodable: status())
        } catch {
            return .error(id: request.id, code: -32000, message: error.localizedDescription)
        }
    }

    /// Uses the last reported numbers, so it never waits for the index.
    public func status() -> IndexServiceStatus {
        let volumes = settings.volumes.compactMap { latest.stats(for: $0) }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        return IndexServiceStatus(
            version: Self.version, build: build, pid: getpid(), startedAt: startedAt, state: state, settings: settings,
            cpuSeconds: cpu, residentBytes: SentinelServiceController.currentResidentBytes(), volumes: volumes
        )
    }

    private var workers: Int {
        settings.priority.workerCount(limit: ProcessInfo.processInfo.activeProcessorCount)
    }

    private func stopIndexing() async {
        guard !activeVolumes.isEmpty else { return }
        activeVolumes = []
        await coordinator.stopAll()
    }

    private func perform(_ method: IndexServiceMethod, parameters: [String: String]) async throws {
        switch method {
        case .status:
            return
        case .pause, .resume:
            try update { $0.isPaused = method == .pause }
        case .setPriority:
            guard let priority = parameters["priority"].flatMap(ScanPriority.init(rawValue:)) else {
                throw IndexServiceError.invalidPriority
            }
            try update { $0.priority = priority }
        case .setVolumes:
            let volumes = try parameters["volumes"].map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            guard !volumes.isEmpty, volumes.allSatisfy({ $0.hasPrefix("/") }) else { throw IndexServiceError.invalidVolumes }
            try update { $0.volumes = volumes.map(VolumeDiskIndex.canonicalizePath) }
        case .rebuild:
            guard state == .indexing else { throw IndexServiceError.notIndexing(state) }
            let volume = VolumeDiskIndex.canonicalizePath(parameters["volume"] ?? settings.volumes.first ?? "/")
            guard activeVolumes.contains(volume) else { throw IndexServiceError.unknownVolume(volume) }
            await coordinator.rebuildVolume(rootPath: volume, maxConcurrency: workers)
        case .save:
            await coordinator.flushCheckpoints()
        }
    }

    private func update(_ change: (inout IndexServiceSettings) -> Void) throws {
        var next = settings
        change(&next)
        if next != settings {
            try FileManager.default.createDirectory(at: paths.directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: paths.settings, options: .atomic)
            settings = next
        }
        decideState()
        applyState()
    }
}

/// The last numbers each volume reported.
private final class LatestStats: @unchecked Sendable {
    private let lock = NSLock()
    private var byVolume: [String: VolumeIndexStats] = [:]

    func store(_ stats: VolumeIndexStats) { lock.withLock { byVolume[stats.rootPath] = stats } }
    func remove(_ volume: String) { lock.withLock { byVolume[volume] = nil } }
    func stats(for volume: String) -> VolumeIndexStats? { lock.withLock { byVolume[volume] } }
}

public enum IndexServiceError: LocalizedError, Equatable {
    case invalidPriority
    case invalidVolumes
    case notIndexing(IndexServiceState)
    case unknownVolume(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPriority: return "Priority must be low, balanced or high."
        case .invalidVolumes: return "Give at least one absolute volume path."
        case .notIndexing(let state): return "The index service is not indexing. Its state is: \(state.label)."
        case .unknownVolume(let path): return "The index service does not index \(path)."
        }
    }
}
