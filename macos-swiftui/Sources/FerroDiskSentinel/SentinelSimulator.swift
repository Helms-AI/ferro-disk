import FerroDiskAcp
import FerroDiskScanner
import Foundation

// MARK: - Dry-Run Simulation Engine

public struct SentinelProfileSimulationBreakdown: Identifiable, Codable, Sendable, Equatable {
    public var id: String { profileId }
    public let profileId: String
    public let profileName: String
    public let matchCount: Int
    public let blockedCount: Int
    public let totalBytes: Int64
    public let totalFiles: Int64

    public init(
        profileId: String,
        profileName: String,
        matchCount: Int,
        blockedCount: Int,
        totalBytes: Int64,
        totalFiles: Int64
    ) {
        self.profileId = profileId
        self.profileName = profileName
        self.matchCount = matchCount
        self.blockedCount = blockedCount
        self.totalBytes = max(0, totalBytes)
        self.totalFiles = max(0, totalFiles)
    }
}

public struct SentinelSimulationSummary: Codable, Sendable, Equatable {
    public let outcome: SentinelPipelineOutcome
    public let perProfile: [SentinelProfileSimulationBreakdown]
    public let durationMs: Int

    public init(
        outcome: SentinelPipelineOutcome,
        perProfile: [SentinelProfileSimulationBreakdown],
        durationMs: Int
    ) {
        self.outcome = outcome
        self.perProfile = perProfile
        self.durationMs = max(0, durationMs)
    }
}

public struct SentinelDryRunSimulator: Sendable {
    private let homeDirectory: String
    private let memoryStore: MachineMemoryStore
    private let processProbe: any SentinelProcessProbe
    private let gitProbe: any SentinelGitSafetyProbe
    private let powerProbe: any SentinelPowerProbe
    private let historyFileURL: URL?
    private let eventsLogURL: URL?

    public init(
        homeDirectory: String = NSHomeDirectory(),
        memoryStore: MachineMemoryStore = MachineMemoryStore(),
        processProbe: any SentinelProcessProbe = DarwinProcessProbe(),
        gitProbe: any SentinelGitSafetyProbe = LiveGitSafetyProbe(),
        powerProbe: any SentinelPowerProbe = DarwinPowerProbe(),
        historyFileURL: URL? = nil,
        eventsLogURL: URL? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.memoryStore = memoryStore
        self.processProbe = processProbe
        self.gitProbe = gitProbe
        self.powerProbe = powerProbe
        self.historyFileURL = historyFileURL
        self.eventsLogURL = eventsLogURL
    }

    /// Discovers concrete candidates matching the selected profiles' triggers (bounded to static prefixes,
    /// zero full-drive walks) and evaluates them in strict `dryRun: true` mode through all 9 stages.
    public func simulate(
        profiles: [SentinelJobProfile],
        globalMode: SentinelGlobalMode,
        includeDisabled: Bool = false,
        maxCandidatesPerProfile: Int = 150,
        maxScanSeconds: Double = 4.0,
        now: Date = Date()
    ) async -> SentinelSimulationSummary {
        let started = CFAbsoluteTimeGetCurrent()
        let deadline = started + max(0.5, maxScanSeconds)
        let activeProfiles = includeDisabled
            ? profiles.map { p -> SentinelJobProfile in
                var copy = p
                copy.enabled = true
                return copy
            }
            : profiles.filter(\.enabled)

        var candidates: [SentinelCandidate] = []
        var seen = Set<String>()
        for profile in activeProfiles {
            let discovered = discoverCandidates(
                for: profile,
                maxCandidates: maxCandidatesPerProfile,
                deadline: deadline
            )
            for cand in discovered where seen.insert(cand.path).inserted {
                candidates.append(cand)
            }
        }

        let pipeline = SentinelGuardedPipeline(
            homeDirectory: homeDirectory,
            memoryStore: memoryStore,
            processProbe: processProbe,
            gitProbe: gitProbe,
            powerProbe: powerProbe,
            executor: NoOpDryRunExecutor(),
            cooldownLedger: InMemoryCooldownLedger(),
            historyFileURL: historyFileURL,
            eventsLogURL: eventsLogURL
        )

        let outcome = await pipeline.evaluate(
            candidates: candidates,
            profiles: activeProfiles,
            globalMode: globalMode,
            dryRun: true,
            now: now
        )

        let matchedByProfile = Dictionary(grouping: outcome.matched, by: \.profileId)
        let blockedByProfile = Dictionary(grouping: outcome.deadLetters, by: \.profileId)
        let breakdown: [SentinelProfileSimulationBreakdown] = activeProfiles.map { profile in
            let matches = matchedByProfile[profile.id] ?? []
            let blocked = blockedByProfile[profile.id] ?? []
            return SentinelProfileSimulationBreakdown(
                profileId: profile.id,
                profileName: profile.name,
                matchCount: matches.count,
                blockedCount: blocked.count,
                totalBytes: matches.reduce(0) { $0 + $1.bytes },
                totalFiles: matches.reduce(0) { $0 + $1.fileCount }
            )
        }

        let durationMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000.0).rounded())
        return SentinelSimulationSummary(
            outcome: outcome,
            perProfile: breakdown,
            durationMs: durationMs
        )
    }

    /// Bounded glob discovery rooted strictly at each trigger's static non-wildcard prefix.
    public func discoverCandidates(
        for profile: SentinelJobProfile,
        maxCandidates: Int = 150,
        deadline: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + 3.0
    ) -> [SentinelCandidate] {
        if profile.action.kind == .pruneGitWorktrees {
            return LinkedWorktreeDiscovery(homeDirectory: homeDirectory).candidates(
                for: profile, limit: maxCandidates, deadline: deadline
            ) { path in
                let totals = DarwinBulkScanner.measureTree(
                    atPath: path, purpose: .cleanup, isCancelled: { CFAbsoluteTimeGetCurrent() >= deadline })
                return IndexedSubtreeTotals(
                    bytes: totals.bytes, fileCount: totals.fileCount, dirCount: 0, restrictedCount: 0)
            }
        }
        let fm = FileManager.default
        var results: [SentinelCandidate] = []
        var seen = Set<String>()

        for trigger in profile.triggers {
            guard let rawGlob = trigger.pathGlob, !rawGlob.isEmpty else { continue }
            let expanded = SentinelTomlCodec.expandPathPrefix(rawGlob, homeDirectory: homeDirectory)
            let patterns = SentinelGlobMatcher.expandBraces(expanded)

            for pattern in patterns {
                if results.count >= maxCandidates || CFAbsoluteTimeGetCurrent() >= deadline { break }
                let hasWildcard = pattern.contains("*") || pattern.contains("?")
                if !hasWildcard {
                    let std = URL(fileURLWithPath: pattern).standardizedFileURL.path
                    if fm.fileExists(atPath: std), seen.insert(std).inserted {
                        if let cand = measureCandidate(atPath: std, source: trigger.kind, deadline: deadline) {
                            results.append(cand)
                        }
                    }
                    continue
                }

                let staticRoot = SentinelObserver.staticDirectoryPrefix(for: pattern)
                guard fm.fileExists(atPath: staticRoot) else { continue }
                let maxDepth = computeMaxWalkDepth(pattern: pattern, staticRoot: staticRoot)
                let matchedPaths = walkMatchingPaths(
                    root: staticRoot,
                    pattern: pattern,
                    maxDepth: maxDepth,
                    limit: maxCandidates - results.count,
                    deadline: deadline
                )
                for path in matchedPaths where seen.insert(path).inserted {
                    if let cand = measureCandidate(atPath: path, source: trigger.kind, deadline: deadline) {
                        results.append(cand)
                    }
                }
            }
        }
        return results
    }

    private func computeMaxWalkDepth(pattern: String, staticRoot: String) -> Int {
        if pattern.contains("**") { return 4 }
        let rootComponents = URL(fileURLWithPath: staticRoot).pathComponents.count
        let patternComponents = URL(fileURLWithPath: pattern).pathComponents.count
        return max(1, min(4, patternComponents - rootComponents + 1))
    }

    private func walkMatchingPaths(
        root: String,
        pattern: String,
        maxDepth: Int,
        limit: Int,
        deadline: CFAbsoluteTime
    ) -> [String] {
        let fm = FileManager.default
        var queue: [(path: String, depth: Int)] = [(root, 0)]
        var matches: [String] = []
        var visited = 0

        while !queue.isEmpty && matches.count < limit && visited < 4_000 && CFAbsoluteTimeGetCurrent() < deadline {
            let (current, depth) = queue.removeFirst()
            visited += 1
            guard let children = try? fm.contentsOfDirectory(atPath: current) else { continue }
            for name in children.sorted() {
                if matches.count >= limit || CFAbsoluteTimeGetCurrent() >= deadline { break }
                let childPath = current == "/" ? "/\(name)" : "\(current)/\(name)"
                let stdChild = URL(fileURLWithPath: childPath).standardizedFileURL.path
                if SentinelGlobMatcher.matches(path: stdChild, glob: pattern, homeDirectory: homeDirectory) {
                    matches.append(stdChild)
                    continue
                }
                if depth + 1 < maxDepth {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: stdChild, isDirectory: &isDir), isDir.boolValue {
                        queue.append((stdChild, depth + 1))
                    }
                }
            }
        }
        return matches
    }

    private func measureCandidate(
        atPath path: String,
        source: SentinelTriggerKind,
        deadline: CFAbsoluteTime
    ) -> SentinelCandidate? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: path) else { return nil }
        let modDate = (attrs[.modificationDate] as? Date) ?? Date()
        let fileType = attrs[.type] as? FileAttributeType
        if fileType == .typeDirectory {
            let totals = DarwinBulkScanner.measureTree(
                atPath: path,
                purpose: .cleanup,
                isCancelled: { CFAbsoluteTimeGetCurrent() >= deadline }
            )
            return SentinelCandidate(
                path: path,
                bytes: totals.bytes,
                fileCount: max(1, totals.fileCount),
                inodeDelta: 0,
                modifiedAt: modDate,
                source: source
            )
        } else {
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return SentinelCandidate(
                path: path,
                bytes: size,
                fileCount: 1,
                inodeDelta: 0,
                modifiedAt: modDate,
                source: source
            )
        }
    }
}

private struct NoOpDryRunExecutor: SentinelFileExecutor {
    func trashItem(atPath path: String) throws {}
    func unlinkCacheItem(atPath path: String) throws {}
    func removeLinkedWorktree(atPath path: String) throws {}
    func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String {
        "dry-run:\(adapter.rawValue)"
    }
}
