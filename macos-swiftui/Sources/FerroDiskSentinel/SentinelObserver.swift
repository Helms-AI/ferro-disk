import Darwin
import FerroDiskScanner
import Foundation

// MARK: - Observation & Velocity Contracts

public enum SentinelHeadroomTier: String, Codable, Sendable, Equatable, Hashable {
    case healthy
    case warning    // < 15%
    case critical   // < 10%
    case emergency  // < 5%

    public static func classify(freePercent: Double) -> SentinelHeadroomTier {
        if freePercent < 5.0 { return .emergency }
        if freePercent < 10.0 { return .critical }
        if freePercent < 15.0 { return .warning }
        return .healthy
    }

    public var displayLabel: String {
        switch self {
        case .healthy: return "Healthy"
        case .warning: return "Low (< 15%)"
        case .critical: return "Critical (< 10%)"
        case .emergency: return "Emergency (< 5%)"
        }
    }
}

public struct SentinelHeadroomStatus: Codable, Sendable, Equatable {
    public let mountPoint: String
    public let volumeName: String
    public let totalBytes: Int64
    public let availableBytes: Int64
    public let freePercent: Double
    public let tier: SentinelHeadroomTier
    public let sampledAt: Date

    public init(
        mountPoint: String,
        volumeName: String,
        totalBytes: Int64,
        availableBytes: Int64,
        sampledAt: Date = Date()
    ) {
        self.mountPoint = mountPoint
        self.volumeName = volumeName
        self.totalBytes = max(0, totalBytes)
        self.availableBytes = max(0, availableBytes)
        let pct = totalBytes > 0 ? (Double(availableBytes) / Double(totalBytes)) * 100.0 : 100.0
        self.freePercent = max(0, min(100, pct))
        self.tier = SentinelHeadroomTier.classify(freePercent: self.freePercent)
        self.sampledAt = sampledAt
    }
}

public struct SentinelBaselineNode: Codable, Sendable, Equatable {
    public let path: String
    public let name: String
    public let bytes: Int64
    public let fileCount: Int64
    public let dirCount: Int64
    public let recordedAt: Date

    public var inodes: Int64 { fileCount + dirCount }

    public init(
        path: String,
        name: String,
        bytes: Int64,
        fileCount: Int64,
        dirCount: Int64,
        recordedAt: Date
    ) {
        self.path = path
        self.name = name
        self.bytes = max(0, bytes)
        self.fileCount = max(0, fileCount)
        self.dirCount = max(0, dirCount)
        self.recordedAt = recordedAt
    }
}

public struct SentinelBaselineSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var indexRevision: UInt64
    public var recordedAt: Date
    public var nodes: [String: SentinelBaselineNode]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        indexRevision: UInt64 = 0,
        recordedAt: Date = Date(timeIntervalSince1970: 0),
        nodes: [String: SentinelBaselineNode] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.indexRevision = indexRevision
        self.recordedAt = recordedAt
        self.nodes = nodes
    }
}

public struct SentinelVelocityAnomaly: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let label: String
    public let deltaBytes: Int64
    public let deltaInodes: Int64
    public let bytesPerHour: Int64
    public let bytesPerDay: Int64
    public let inodesPerHour: Int64
    public let windowHours: Double
    public let severity: String // "warning" | "critical"
    public let summary: String
    public let detectedAt: Date

    public init(
        id: String = "anom_\(UUID().uuidString.prefix(10).lowercased())",
        path: String,
        label: String,
        deltaBytes: Int64,
        deltaInodes: Int64,
        bytesPerHour: Int64,
        bytesPerDay: Int64,
        inodesPerHour: Int64,
        windowHours: Double,
        severity: String,
        summary: String,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.path = path
        self.label = label
        self.deltaBytes = deltaBytes
        self.deltaInodes = deltaInodes
        self.bytesPerHour = bytesPerHour
        self.bytesPerDay = bytesPerDay
        self.inodesPerHour = inodesPerHour
        self.windowHours = windowHours
        self.severity = severity
        self.summary = summary
        self.detectedAt = detectedAt
    }
}

public struct SentinelScreenCacheSignal: Codable, Sendable, Equatable {
    public let screenId: String
    public let filePath: String
    public let modifiedAt: Date

    public init(screenId: String, filePath: String, modifiedAt: Date) {
        self.screenId = screenId
        self.filePath = filePath
        self.modifiedAt = modifiedAt
    }
}

public struct SentinelObservationReport: Codable, Sendable, Equatable {
    public let observedAt: Date
    public let indexRevision: UInt64
    public let headroom: SentinelHeadroomStatus?
    public let anomalies: [SentinelVelocityAnomaly]
    public let screenCacheSignals: [SentinelScreenCacheSignal]
    public let candidates: [SentinelCandidate]

    public init(
        observedAt: Date = Date(),
        indexRevision: UInt64,
        headroom: SentinelHeadroomStatus?,
        anomalies: [SentinelVelocityAnomaly],
        screenCacheSignals: [SentinelScreenCacheSignal],
        candidates: [SentinelCandidate]
    ) {
        self.observedAt = observedAt
        self.indexRevision = indexRevision
        self.headroom = headroom
        self.anomalies = anomalies
        self.screenCacheSignals = screenCacheSignals
        self.candidates = candidates
    }
}

// MARK: - Zero-Redundant-Scan Observer

public actor SentinelObserver {
    public static let watchedScreenCacheIds: [String] = [
        "storage_cleanup",
        "files_large",
        "files_duplicates",
        "system_health",
    ]

    public static let warningBytesPerHourThreshold: Int64 = 1_073_741_824    // 1 GiB/hr
    public static let criticalBytesPerHourThreshold: Int64 = 5_368_709_120   // 5 GiB/hr
    public static let warningInodesPerHourThreshold: Int64 = 15_000
    public static let criticalInodesPerHourThreshold: Int64 = 50_000
    public static let inodeStormDeltaThreshold: Int64 = 25_000

    private let baselineURL: URL
    private let screenCacheDirectory: URL
    private let indexSnapshotURL: URL
    private let sizeHistoryURL: URL
    private let homeDirectory: String

    private var baseline: SentinelBaselineSnapshot
    private var sizes: [String: SentinelSizeHistory]
    private var lastScreenCacheMtimes: [String: Date] = [:]
    private var appRevision: UInt64?
    private var latestAnomalies: [SentinelVelocityAnomaly] = []

    public init(
        baselineURL: URL? = nil,
        screenCacheDirectory: URL? = nil,
        indexSnapshotURL: URL? = nil,
        sizeHistoryURL: URL? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.homeDirectory = homeDirectory
        let appSupport = SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory)
        let resolvedBaselineURL = baselineURL ?? appSupport.appendingPathComponent("sentinel-baseline.json")
        self.baselineURL = resolvedBaselineURL
        self.screenCacheDirectory = screenCacheDirectory ?? appSupport.appendingPathComponent("screen-cache", isDirectory: true)
        self.indexSnapshotURL = indexSnapshotURL ?? appSupport.appendingPathComponent("indexes/root.ferroidx")
        let resolvedSizeHistoryURL = sizeHistoryURL
            ?? resolvedBaselineURL.deletingLastPathComponent().appendingPathComponent("sentinel-size-history.json")
        self.sizeHistoryURL = resolvedSizeHistoryURL
        self.baseline = Self.loadBaseline(from: resolvedBaselineURL)
        self.sizes = Self.loadSizes(from: resolvedSizeHistoryURL)
    }

    /// The app already has an index. Read only the five watched directories
    /// and retain the last result on repeated visits.
    public func appAnomalies(using index: any DiskIndexReading) async -> [SentinelVelocityAnomaly]? {
        let previous = appRevision
        let roots = [homeDirectory, homeDirectory + "/Library/Caches", homeDirectory + "/Library/Developer",
                     homeDirectory + "/.config", "/private/var/folders"]
        let sample = await index.sentinelSample(roots: roots, previous: previous)
        guard let sample, !Task.isCancelled else { return nil }
        if sample.revision != previous {
            // The daemon owns the size history, so the app must not overwrite it.
            _ = observeSlices(sample.slices, indexRevision: sample.revision, recordsSizes: false)
            appRevision = sample.revision
        }
        return latestAnomalies
    }

    public func currentIndexRevision() -> UInt64 {
        baseline.indexRevision
    }

    public func recentAnomalies() -> [SentinelVelocityAnomaly] {
        latestAnomalies
    }

    public func readHeadroom(mountPoint: String = "/", now: Date = Date()) -> SentinelHeadroomStatus? {
        guard let snap = VolumeSpaceReader.read(atPath: mountPoint, fallbackName: "Macintosh HD") else {
            return nil
        }
        return SentinelHeadroomStatus(
            mountPoint: snap.mountPoint,
            volumeName: snap.name,
            totalBytes: snap.totalBytes,
            availableBytes: snap.availableBytes,
            sampledAt: now
        )
    }

    /// Reads `indexes/root.ferroidx` directly without re-scanning the drive, diffs top-level
    /// home and system slices against `sentinel-baseline.json`, and returns velocity anomalies.
    /// Folders that a profile names exactly are measured too, wherever they are.
    public func observeLiveIndex(
        for profiles: [SentinelJobProfile] = [], now: Date = Date()
    ) -> SentinelObservationReport {
        let headroom = readHeadroom(now: now)
        let screenSignals = detectChangedScreenCaches()

        guard FileManager.default.fileExists(atPath: indexSnapshotURL.path),
              let index = VolumeDiskIndex.load(from: indexSnapshotURL) else {
            return SentinelObservationReport(
                observedAt: now,
                indexRevision: baseline.indexRevision,
                headroom: headroom,
                anomalies: [],
                screenCacheSignals: screenSignals,
                candidates: []
            )
        }

        let stats = index.stats(isBuilding: false, isCatchingUp: false, isWatchingLive: false)
        var slices: [IndexedFolderSlice] = []
        let watchRoots = [
            homeDirectory,
            "\(homeDirectory)/Library/Caches",
            "\(homeDirectory)/Library/Developer",
            "\(homeDirectory)/.config",
            "/private/var/folders",
        ]
        var seen = Set<String>()
        for root in watchRoots {
            if let listing = index.directChildren(atPath: root) {
                for child in listing.children where seen.insert(child.path).inserted {
                    slices.append(child)
                }
            }
        }

        for path in Self.exactPaths(in: profiles, homeDirectory: homeDirectory) where seen.insert(path).inserted {
            guard let totals = index.subtreeTotals(atPath: path) else { continue }
            slices.append(IndexedFolderSlice(
                name: URL(fileURLWithPath: path).lastPathComponent, path: path, bytes: totals.bytes,
                isDirectory: true, fileCount: totals.fileCount, dirCount: totals.dirCount))
        }

        return observeSlices(
            slices,
            indexRevision: stats.revision,
            now: now,
            headroomOverride: headroom,
            screenSignalsOverride: screenSignals
        )
    }

    /// Measures recipes with the saved index, so this does not walk their folders.
    public func surveyRecipes(_ recipes: [SentinelRecipe]) -> [SentinelRecipeFinding] {
        let index = VolumeDiskIndex.load(from: indexSnapshotURL)
        return SentinelRecipeSurvey { index?.subtreeTotals(atPath: $0)?.bytes }.run(recipes)
    }

    public nonisolated func recipesNeedingNewAnswer() -> [SentinelRecipe] {
        SentinelRecipePermissions(homeDirectory: homeDirectory)
            .needingNewAnswer(among: SentinelRecipeStore(homeDirectory: homeDirectory).load().recipes)
    }

    /// Cleans the recipes the user allowed. Blocks until it is done, so call it
    /// from a background task.
    public nonisolated func cleanRecipes() -> [SentinelRecipeCleanup] {
        let home = homeDirectory
        guard let rules = SentinelCleaningRules.current(homeDirectory: home), !rules.allowed.isEmpty,
              let saved = try? FileManager.default.attributesOfItem(atPath: indexSnapshotURL.path)[.modificationDate] as? Date,
              let index = VolumeDiskIndex.load(from: indexSnapshotURL) else { return [] }
        return SentinelRecipeCleaner(homeDirectory: home) { index.subtreeTotals(atPath: $0)?.bytes }
            .clean(SentinelRecipeStore(homeDirectory: home).load().recipes, measuredAt: saved) {
                SentinelCleaningRules.current(homeDirectory: home)
            }
    }

    /// Large folders that no recipe covers, or nil without a saved index.
    /// Blocks while it checks them, so call it from a background task.
    public nonisolated func unknownFolders(
        besides recipes: [SentinelRecipe], minimumBytes: Int64, limit: Int
    ) async -> [SentinelUnknownFolder]? {
        guard let index = VolumeDiskIndex.load(from: indexSnapshotURL) else { return nil }
        return SentinelUnknownFolderFinder(
            homeDirectory: homeDirectory, covered: recipes.flatMap(\.paths), minimumBytes: minimumBytes
        ) { index.directChildren(atPath: $0) }.find(limit: limit)
    }

    static func exactPaths(in profiles: [SentinelJobProfile], homeDirectory: String) -> [String] {
        profiles.filter(\.enabled).flatMap(\.triggers).compactMap(\.pathGlob)
            .flatMap { SentinelGlobMatcher.expandBraces(
                SentinelTomlCodec.expandPathPrefix($0, homeDirectory: homeDirectory)) }
            .filter { $0.hasPrefix("/") && !$0.contains(where: { "*?[".contains($0) }) }
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Sweeps whole worktrees for profiles that prune them. Sizes come from the
    /// saved index, so this does not walk worktree contents.
    public func sweepWorktrees(for profiles: [SentinelJobProfile]) -> [SentinelCandidate] {
        let pruning = profiles.filter { $0.enabled && $0.action.kind == .pruneGitWorktrees }
        guard !pruning.isEmpty else { return [] }
        let index = VolumeDiskIndex.load(from: indexSnapshotURL)
        let discovery = LinkedWorktreeDiscovery(homeDirectory: homeDirectory)
        var seen: Set<String> = []
        return pruning
            .flatMap { discovery.candidates(for: $0) { index?.subtreeTotals(atPath: $0) } }
            .filter { seen.insert($0.path).inserted }
    }

    /// Facts for a playbook, sized from the saved index.
    public nonisolated func playbookItems(for playbook: SentinelPlaybook) async -> [SentinelPlaybookItem] {
        measurePlaybook(playbook)
    }

    /// Blocks until every folder is checked, so call it from a background task.
    public nonisolated func measurePlaybook(_ playbook: SentinelPlaybook) -> [SentinelPlaybookItem] {
        let index = VolumeDiskIndex.load(from: indexSnapshotURL)
        return WorktreeFactCollector(homeDirectory: homeDirectory).collect(roots: playbook.roots) {
            index?.subtreeTotals(atPath: $0)
        }
    }

    /// Pure slice-diffing entry point (used both by `observeLiveIndex` and deterministic tests).
    public func observeSlices(
        _ slices: [IndexedFolderSlice],
        indexRevision: UInt64,
        now: Date = Date(),
        headroomOverride: SentinelHeadroomStatus? = nil,
        screenSignalsOverride: [SentinelScreenCacheSignal]? = nil,
        recordsSizes: Bool = true
    ) -> SentinelObservationReport {
        let headroom = headroomOverride ?? readHeadroom(now: now)
        let screenSignals = screenSignalsOverride ?? detectChangedScreenCaches()

        // Skip redundant diffing if revision has not advanced and baseline is already populated.
        if baseline.indexRevision != 0 && indexRevision == baseline.indexRevision && !baseline.nodes.isEmpty {
            return SentinelObservationReport(
                observedAt: now,
                indexRevision: indexRevision,
                headroom: headroom,
                anomalies: [],
                screenCacheSignals: screenSignals,
                candidates: []
            )
        }

        let hasPreviousBaseline = !baseline.nodes.isEmpty
        var anomalies: [SentinelVelocityAnomaly] = []
        var candidates: [SentinelCandidate] = []
        var nextNodes = baseline.nodes

        for slice in slices {
            let stdPath = URL(fileURLWithPath: slice.path).standardizedFileURL.path
            let currentNode = SentinelBaselineNode(
                path: stdPath,
                name: slice.name,
                bytes: slice.bytes,
                fileCount: slice.fileCount,
                dirCount: slice.dirCount,
                recordedAt: now
            )

            if recordsSizes {
                sizes[stdPath, default: SentinelSizeHistory()]
                    .record(bytes: currentNode.bytes, inodes: currentNode.inodes, at: now)
            }

            if hasPreviousBaseline, let prev = baseline.nodes[stdPath] {
                let deltaBytes = currentNode.bytes - prev.bytes
                let deltaInodes = currentNode.inodes - prev.inodes
                let elapsedSeconds = max(60.0, now.timeIntervalSince(prev.recordedAt))
                let windowHours = elapsedSeconds / 3600.0
                let bytesPerHour = Int64((Double(max(0, deltaBytes)) / windowHours).rounded())
                let bytesPerDay = bytesPerHour * 24
                let inodesPerHour = Int64((Double(max(0, deltaInodes)) / windowHours).rounded())

                let isCritical = bytesPerHour >= Self.criticalBytesPerHourThreshold
                    || inodesPerHour >= Self.criticalInodesPerHourThreshold
                let isWarning = bytesPerHour >= Self.warningBytesPerHourThreshold
                    || inodesPerHour >= Self.warningInodesPerHourThreshold
                    || deltaInodes >= Self.inodeStormDeltaThreshold

                if isCritical || isWarning {
                    let severity = isCritical ? "critical" : "warning"
                    let summary = Self.formatAnomalySummary(
                        label: slice.name,
                        deltaBytes: deltaBytes,
                        deltaInodes: deltaInodes,
                        bytesPerHour: bytesPerHour,
                        inodesPerHour: inodesPerHour
                    )
                    anomalies.append(SentinelVelocityAnomaly(
                        path: stdPath,
                        label: slice.name,
                        deltaBytes: deltaBytes,
                        deltaInodes: deltaInodes,
                        bytesPerHour: bytesPerHour,
                        bytesPerDay: bytesPerDay,
                        inodesPerHour: inodesPerHour,
                        windowHours: windowHours,
                        severity: severity,
                        summary: summary,
                        detectedAt: now
                    ))
                }
            }

            let previous = baseline.nodes[stdPath]
            candidates.append(SentinelCandidate(
                path: stdPath,
                bytes: currentNode.bytes,
                fileCount: currentNode.fileCount,
                inodeDelta: max(0, currentNode.inodes - (previous?.inodes ?? currentNode.inodes)),
                modifiedAt: now,
                source: .indexDelta,
                sizeHistory: sizes[stdPath],
                hasGrown: previous.map { currentNode.bytes > $0.bytes || currentNode.inodes > $0.inodes } ?? false
            ))

            nextNodes[stdPath] = currentNode
        }

        anomalies.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity == "critical" }
            if lhs.deltaBytes != rhs.deltaBytes { return lhs.deltaBytes > rhs.deltaBytes }
            return lhs.deltaInodes > rhs.deltaInodes
        }

        baseline = SentinelBaselineSnapshot(
            schemaVersion: SentinelBaselineSnapshot.currentSchemaVersion,
            indexRevision: indexRevision,
            recordedAt: now,
            nodes: nextNodes
        )
        persistBaseline()
        if recordsSizes { persistSizes(now: now) }

        if !anomalies.isEmpty {
            latestAnomalies = Array((anomalies + latestAnomalies).prefix(50))
        }

        return SentinelObservationReport(
            observedAt: now,
            indexRevision: indexRevision,
            headroom: headroom,
            anomalies: anomalies,
            screenCacheSignals: screenSignals,
            candidates: candidates
        )
    }

    public func detectChangedScreenCaches() -> [SentinelScreenCacheSignal] {
        let fm = FileManager.default
        var signals: [SentinelScreenCacheSignal] = []
        for screenId in Self.watchedScreenCacheIds {
            let url = screenCacheDirectory.appendingPathComponent("\(screenId).json")
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let mtime = attrs[.modificationDate] as? Date else {
                continue
            }
            if let prev = lastScreenCacheMtimes[screenId], prev >= mtime {
                continue
            }
            lastScreenCacheMtimes[screenId] = mtime
            signals.append(SentinelScreenCacheSignal(
                screenId: screenId,
                filePath: url.path,
                modifiedAt: mtime
            ))
        }
        return signals
    }

    /// Derives minimal non-overlapping watch roots strictly for enabled profiles (used in headless mode).
    public static func deriveHeadlessWatchRoots(
        from profiles: [SentinelJobProfile],
        homeDirectory: String = NSHomeDirectory()
    ) -> [String] {
        var rawRoots: Set<String> = []
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        for profile in profiles where profile.enabled {
            for trigger in profile.triggers {
                guard let glob = trigger.pathGlob, !glob.isEmpty else { continue }
                let expanded = SentinelTomlCodec.expandPathPrefix(glob, homeDirectory: homeDirectory)
                let prefix = staticDirectoryPrefix(for: expanded)
                let std = URL(fileURLWithPath: prefix).standardizedFileURL.path
                if std != "/" && std != stdHome {
                    rawRoots.insert(std)
                }
            }
        }
        let sorted = rawRoots.sorted { $0.count < $1.count }
        var collapsed: [String] = []
        for candidate in sorted {
            let covered = collapsed.contains { root in
                candidate == root || candidate.hasPrefix(root + "/")
            }
            if !covered {
                collapsed.append(candidate)
            }
        }
        return collapsed.sorted()
    }

    public static func staticDirectoryPrefix(for expandedGlob: String) -> String {
        var out = ""
        for ch in expandedGlob {
            if ch == "*" || ch == "?" || ch == "{" || ch == "[" {
                break
            }
            out.append(ch)
        }
        if out.isEmpty { return "/" }
        if out.hasSuffix("/") {
            let trimmed = String(out.dropLast())
            return trimmed.isEmpty ? "/" : trimmed
        }
        // If there was a wildcard directly attached to a filename segment, walk up to its parent directory.
        if out.count < expandedGlob.count {
            let parent = URL(fileURLWithPath: out).deletingLastPathComponent().path
            return parent.isEmpty ? "/" : parent
        }
        return out
    }

    // MARK: - Persistence & Formatting

    private static func loadBaseline(from url: URL) -> SentinelBaselineSnapshot {
        guard let data = try? Data(contentsOf: url) else {
            return SentinelBaselineSnapshot()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SentinelBaselineSnapshot.self, from: data)) ?? SentinelBaselineSnapshot()
    }

    private func persistBaseline() {
        try? FileManager.default.createDirectory(
            at: baselineURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(baseline) {
            try? data.write(to: baselineURL, options: .atomic)
        }
    }

    private static func loadSizes(from url: URL) -> [String: SentinelSizeHistory] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: SentinelSizeHistory].self, from: data)) ?? [:]
    }

    private func persistSizes(now: Date) {
        sizes = sizes.filter { $0.value.lastMeasured.map { now.timeIntervalSince($0) < 30 * 86_400 } ?? false }
        if let data = try? JSONEncoder().encode(sizes) { try? data.write(to: sizeHistoryURL, options: .atomic) }
    }

    private static func formatAnomalySummary(
        label: String,
        deltaBytes: Int64,
        deltaInodes: Int64,
        bytesPerHour: Int64,
        inodesPerHour: Int64
    ) -> String {
        var parts: [String] = []
        if deltaBytes > 0 {
            let gb = Double(deltaBytes) / 1_073_741_824.0
            let rate = Double(bytesPerHour) / 1_073_741_824.0
            parts.append(String(format: "+%.2f GiB (%.2f GiB/hr)", gb, rate))
        }
        if deltaInodes >= 1_000 {
            parts.append("+\(deltaInodes) inodes (\(inodesPerHour)/hr)")
        }
        let detail = parts.isEmpty ? "rapid change detected" : parts.joined(separator: " · ")
        return "\(label): \(detail)"
    }
}

// MARK: - kqueue File / Directory Watcher (Zero-Polling Hot Reload & Index Delta)

public final class SentinelKqueueWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var sources: [DispatchSourceFileSystemObject] = []
    private let queue: DispatchQueue

    public init(label: String = "ai.helms.ferrodisk.sentinel.kqueue") {
        self.queue = DispatchQueue(label: label, qos: .background)
    }

    public func watch(paths: [String], onChange: @escaping @Sendable (String) -> Void) {
        stop()
        var created: [DispatchSourceFileSystemObject] = []
        for rawPath in paths {
            let std = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            let fd = open(std, O_EVTONLY)
            if fd < 0 { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .rename, .delete, .attrib],
                queue: queue
            )
            source.setEventHandler {
                onChange(std)
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            created.append(source)
        }
        lock.lock()
        sources = created
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let old = sources
        sources = []
        lock.unlock()
        for src in old {
            src.cancel()
        }
    }

    deinit {
        stop()
    }
}

// MARK: - Headless FSEvents Fallback (Reuses FSEventsWatcher + AdaptiveBurstCoalescer)

public final class SentinelHeadlessWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var watchers: [FSEventsWatcher] = []
    private var coalescer = AdaptiveBurstCoalescer(
        normalDebounceSeconds: 1.5,
        burstDebounceSeconds: 5.0,
        burstThresholdPerTwoSeconds: 150
    )
    private var pendingTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "ai.helms.ferrodisk.sentinel.headless", qos: .background)

    public init() {}

    public func start(
        roots: [String],
        onDirtyPaths: @escaping @Sendable ([String]) -> Void
    ) {
        stop()
        let fm = FileManager.default
        let existingRoots = roots.filter { fm.fileExists(atPath: $0) }
        var started: [FSEventsWatcher] = []
        for root in existingRoots {
            let watcher = FSEventsWatcher(
                rootPath: root,
                sinceWhen: 0,
                latencySeconds: 1.5
            ) { [weak self] batch in
                self?.ingest(batch, onDirtyPaths: onDirtyPaths)
            }
            started.append(watcher)
        }
        lock.lock()
        watchers = started
        lock.unlock()
    }

    private func ingest(_ batch: FSEventsBatch, onDirtyPaths: @escaping @Sendable ([String]) -> Void) {
        lock.lock()
        coalescer.ingest(batch)
        let delay = coalescer.currentDebounceSeconds()
        if pendingTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + delay)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.pendingTimer?.cancel()
                self.pendingTimer = nil
                let plan = self.coalescer.drain()
                self.lock.unlock()
                let paths = Array(Set(plan.dirtyDirs + plan.dirtySubtrees)).sorted()
                if !paths.isEmpty {
                    onDirtyPaths(paths)
                }
            }
            pendingTimer = timer
            timer.resume()
        }
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let oldWatchers = watchers
        watchers = []
        pendingTimer?.cancel()
        pendingTimer = nil
        lock.unlock()
        for w in oldWatchers {
            w.stop()
        }
    }

    deinit {
        stop()
    }
}


private struct SentinelIndexSample: Sendable {
    let revision: UInt64
    let slices: [IndexedFolderSlice]
}

private extension DiskIndexReading {
    func sentinelSample(roots: [String], previous: UInt64?) async -> SentinelIndexSample? {
        guard let stats = await stats(forRoot: "/"), !stats.isBuilding else { return nil }
        if previous == stats.revision { return SentinelIndexSample(revision: stats.revision, slices: []) }
        var seen = Set<String>()
        var slices: [IndexedFolderSlice] = []
        for root in roots {
            let children = await directChildren(atPath: root, excludedPatterns: [])?.children ?? []
            slices += children.filter { seen.insert($0.path).inserted }
        }
        guard !slices.isEmpty else { return nil }
        return SentinelIndexSample(revision: stats.revision, slices: slices)
    }
}
