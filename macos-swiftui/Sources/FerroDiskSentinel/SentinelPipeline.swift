import FerroDiskAcp
import FerroDiskScanner
import Foundation

// MARK: - Fail-Closed 9-Stage Guarded Execution Pipeline

public actor SentinelGuardedPipeline {
    private struct HistoryReceiptEntry: Codable, Sendable {
        let id: String
        let timestamp: Date
        let title: String
        let scope: String
        let reclaimedBytes: Int64
        let itemCount: Int
        let freeBeforeBytes: Int64
        let freeAfterBytes: Int64
        let status: String
    }

    static let shortestAlertGapMinutes = 15

    private let homeDirectory: String
    private let memoryStore: MachineMemoryStore
    private let processProbe: any SentinelProcessProbe
    private let gitProbe: any SentinelGitSafetyProbe
    private let powerProbe: any SentinelPowerProbe
    private let executor: any SentinelFileExecutor
    private let cooldownLedger: any SentinelCooldownLedger
    private let historyFileURL: URL
    private let eventsLogURL: URL

    public init(
        homeDirectory: String = NSHomeDirectory(),
        memoryStore: MachineMemoryStore = MachineMemoryStore(),
        processProbe: any SentinelProcessProbe = DarwinProcessProbe(),
        gitProbe: any SentinelGitSafetyProbe = LiveGitSafetyProbe(),
        powerProbe: any SentinelPowerProbe = DarwinPowerProbe(),
        executor: any SentinelFileExecutor = LiveSentinelExecutor(),
        cooldownLedger: any SentinelCooldownLedger = InMemoryCooldownLedger(),
        historyFileURL: URL? = nil,
        eventsLogURL: URL? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.memoryStore = memoryStore
        self.processProbe = processProbe
        self.gitProbe = gitProbe
        self.powerProbe = powerProbe
        self.executor = executor
        self.cooldownLedger = cooldownLedger
        let appSupport = SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory)
        self.historyFileURL = historyFileURL ?? appSupport.appendingPathComponent("history.json")
        self.eventsLogURL = eventsLogURL ?? appSupport.appendingPathComponent("sentinel-events.jsonl")
    }

    /// Evaluates candidates through all 9 fail-closed stages in priority order.
    public func evaluate(
        candidates: [SentinelCandidate],
        profiles: [SentinelJobProfile],
        globalMode: SentinelGlobalMode,
        dryRun: Bool,
        now: Date = Date()
    ) async -> SentinelPipelineOutcome {
        let runId = "srun_\(Int(now.timeIntervalSince1970))_\(UUID().uuidString.prefix(8).lowercased())"
        let enabledProfiles = profiles
            .filter(\.enabled)
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.id < rhs.id
            }

        let memorySnapshot = await memoryStore.snapshot()
        let keepPaths = memorySnapshot.preferences
            .filter { $0.sentiment == .keep }
            .map(\.path)
        let activeBuilds = processProbe.activeBuildProcesses()
        let onAcPower = powerProbe.isOnAcPower()
        var openPaths: SentinelOpenPathSnapshot?

        var matched: [SentinelActionMatch] = []
        var deadLetters: [SentinelDeadLetterEntry] = []
        var eventRecords: [SentinelEventRecord] = []
        var seenPaths = Set<String>()
        var bytesUsedByProfile: [String: Int64] = [:]
        var filesUsedByProfile: [String: Int64] = [:]
        var mutatedProfiles = Set<String>()
        var totalMatchedBytes: Int64 = 0
        var totalReclaimedBytes: Int64 = 0
        var totalMatchedFiles: Int64 = 0

        let volBefore = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")?.availableBytes ?? 0

        for candidate in candidates {
            // Stage 1: Signal Intake
            let expanded = SentinelTomlCodec.expandPathPrefix(candidate.path, homeDirectory: homeDirectory)
            let stdPath = URL(fileURLWithPath: expanded).standardizedFileURL.path
            guard !stdPath.isEmpty, stdPath.hasPrefix("/") else {
                deadLetters.append(SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: "unmatched",
                    path: candidate.path,
                    stage: .signalIntake,
                    reason: "Invalid or non-absolute candidate path"
                ))
                continue
            }

            // Stage 2: Profile Matcher (priority-ordered 1-to-N)
            guard let profile = matchProfile(
                for: candidate,
                stdPath: stdPath,
                profiles: enabledProfiles,
                rehearsal: dryRun,
                now: now
            ) else {
                continue
            }

            // Stage 3: Cooldown & Dedup Filter
            guard seenPaths.insert(stdPath).inserted else {
                deadLetters.append(SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .cooldownDedup,
                    reason: "Duplicate path already evaluated in this run"
                ))
                continue
            }

            if !dryRun && profile.budget.cooldownMinutes > 0,
               let lastRun = await cooldownLedger.lastRunDate(forProfileId: profile.id),
               now.timeIntervalSince(lastRun) < Double(profile.budget.cooldownMinutes * 60) {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .cooldownDedup,
                    reason: "Profile '\(profile.id)' is inside its \(profile.budget.cooldownMinutes)m cooldown window"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            let effectiveMode = SentinelOperatingMode.resolveEffective(
                profileMode: profile.mode,
                globalCeiling: globalMode
            )
            let willMutate = !dryRun && effectiveMode != .observeOnly && profile.action.kind.isMutating
            // Everything below protects files from a cleanup. A profile that
            // can only notify has nothing to protect them from.
            let watchOnly = !profile.action.kind.isMutating

            // Stage 4: FerroSafetyPolicy Gate (protected OS roots, symlinks, root/Home/Downloads/Trash)
            if !watchOnly, let safetyReason = FerroSafetyPolicy.blockReason(
                for: stdPath,
                homeDirectory: homeDirectory,
                keepSuppressedPaths: []
            ) {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .safetyPolicy,
                    reason: safetyReason
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            // Stage 5: MachineMemoryStore .keep Gate (unconditional override across all profiles)
            if isKeptPath(stdPath, keepPaths: keepPaths) {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .machineMemoryKeep,
                    reason: "Marked as Keep in on-device Machine Memory"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            // Stage 6: iCloud / CloudStorage Gate (never auto-deletes synced items)
            if let cloudReason = SentinelCloudStorageGuard.blockReason(
                forPath: stdPath,
                homeDirectory: homeDirectory
            ), profile.action.kind.isMutating {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .cloudStorage,
                    reason: cloudReason
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            // Stage 7: Live Process, Open Handles, Active Build, Mounted DMG & AC Power Gate
            if profile.guards.requireOnAcPower && !onAcPower && willMutate {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .liveProcess,
                    reason: "Paused on battery power (require_on_ac_power = true)"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            if !watchOnly && (profile.guards.requireNoOpenHandles || profile.action.kind == .pruneGitWorktrees) {
                // Share one reading between candidates, but look again
                // immediately before changing anything.
                if openPaths == nil { openPaths = processProbe.openPathSnapshot() }
                let holder = willMutate || openPaths == nil
                    ? processProbe.openHandleHolder(forPath: stdPath)
                    : openPaths?.holder(forPath: stdPath)
                if let holder {
                    let entry = SentinelDeadLetterEntry(
                        timestamp: now,
                        profileId: profile.id,
                        path: stdPath,
                        stage: .liveProcess,
                        reason: "Open file handle held by \(holder)"
                    )
                    deadLetters.append(entry)
                    eventRecords.append(deadLetterEvent(entry))
                    continue
                }
                if processProbe.hasMountedDiskImage(underPath: stdPath) {
                    let entry = SentinelDeadLetterEntry(
                        timestamp: now,
                        profileId: profile.id,
                        path: stdPath,
                        stage: .liveProcess,
                        reason: "Active mounted disk image detected under target path"
                    )
                    deadLetters.append(entry)
                    eventRecords.append(deadLetterEvent(entry))
                    continue
                }
            }

            // Shared caches serve every build. A worktree only matters to
            // processes using it, which the check above already covers.
            if !watchOnly && !activeBuilds.isEmpty && profile.category == .caches {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .liveProcess,
                    reason: "Active build/runtime process detected: \(activeBuilds.joined(separator: ", "))"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            // Stage 8: Git Safety Gate
            if !watchOnly && (profile.guards.requireGitCleanMerged || profile.action.kind == .pruneGitWorktrees) {
                let gitState = gitProbe.inspectWorktree(atPath: stdPath)
                switch gitState {
                case .cleanMergedSecondary:
                    break
                case .notAGitWorktree:
                    if profile.action.kind == .pruneGitWorktrees {
                        let entry = SentinelDeadLetterEntry(
                            timestamp: now,
                            profileId: profile.id,
                            path: stdPath,
                            stage: .gitSafety,
                            reason: "Target is not a linked Git worktree"
                        )
                        deadLetters.append(entry)
                        eventRecords.append(deadLetterEvent(entry))
                        continue
                    }
                case .primaryBranch(let detail),
                     .dirty(let detail),
                     .unmerged(let detail),
                     .unpushed(let detail),
                     .ignoredFiles(let detail),
                     .locked(let detail),
                     .indeterminate(let detail):
                    let entry = SentinelDeadLetterEntry(
                        timestamp: now,
                        profileId: profile.id,
                        path: stdPath,
                        stage: .gitSafety,
                        reason: "Git safety blocked: \(detail)"
                    )
                    deadLetters.append(entry)
                    eventRecords.append(deadLetterEvent(entry))
                    continue
                }
            }

            // Stage 9: Budget Cap & Execution / Receipt Ledger
            let usedBytes = bytesUsedByProfile[profile.id, default: 0]
            let usedFiles = filesUsedByProfile[profile.id, default: 0]
            if !watchOnly && profile.budget.maxBytesPerRun > 0 && (usedBytes + candidate.bytes) > profile.budget.maxBytesPerRun {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .budgetReceipt,
                    reason: "Exceeds max_bytes_per_run cap (\(profile.budget.maxBytesPerRun) bytes)"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }
            if !watchOnly && profile.budget.maxFilesPerRun > 0 && (usedFiles + candidate.fileCount) > profile.budget.maxFilesPerRun {
                let entry = SentinelDeadLetterEntry(
                    timestamp: now,
                    profileId: profile.id,
                    path: stdPath,
                    stage: .budgetReceipt,
                    reason: "Exceeds max_files_per_run cap (\(profile.budget.maxFilesPerRun) files)"
                )
                deadLetters.append(entry)
                eventRecords.append(deadLetterEvent(entry))
                continue
            }

            // Sentinel looks every minute. Say the same thing once per cooldown.
            if !dryRun && !willMutate {
                let alertKey = "alert|\(profile.id)|\(stdPath)"
                let quiet = Double(max(Self.shortestAlertGapMinutes, profile.budget.cooldownMinutes) * 60)
                if let last = await cooldownLedger.lastRunDate(forProfileId: alertKey),
                   now.timeIntervalSince(last) < quiet { continue }
                await cooldownLedger.recordRun(forProfileId: alertKey, at: now)
            }

            bytesUsedByProfile[profile.id] = usedBytes + candidate.bytes
            filesUsedByProfile[profile.id] = usedFiles + candidate.fileCount
            totalMatchedBytes += candidate.bytes
            totalMatchedFiles += candidate.fileCount

            var didExecute = false
            let wouldAct = profile.action.changesFiles(in: effectiveMode)
            var outcomeLabel = switch (dryRun, wouldAct) {
            case (true, true): "It would act on this"
            case (true, false): "It would tell you about this"
            case (false, _): "Told you, and changed nothing"
            }

            if willMutate {
                do {
                    switch profile.action.kind {
                    case .notifyOnly:
                        outcomeLabel = "Told you, and changed nothing"
                    case .pruneGitWorktrees:
                        // Git removal bypasses the Trash, so Auto-Trash only reports it.
                        if effectiveMode == .guardedReclaim {
                            try executor.removeLinkedWorktree(atPath: stdPath)
                            didExecute = true
                            totalReclaimedBytes += candidate.bytes
                            mutatedProfiles.insert(profile.id)
                            outcomeLabel = "Removed the worktree for good and kept its branch"
                        } else {
                            outcomeLabel = "Told you only. Removing a worktree needs Guarded Reclaim"
                        }
                    case .trashPaths:
                        try executor.trashItem(atPath: stdPath)
                        didExecute = true
                        totalReclaimedBytes += candidate.bytes
                        mutatedProfiles.insert(profile.id)
                        outcomeLabel = "Moved to Trash"
                    case .directUnlinkCache:
                        if effectiveMode == .guardedReclaim {
                            try executor.unlinkCacheItem(atPath: stdPath)
                            didExecute = true
                            totalReclaimedBytes += candidate.bytes
                            mutatedProfiles.insert(profile.id)
                            outcomeLabel = "Deleted for good"
                        } else {
                            try executor.trashItem(atPath: stdPath)
                            didExecute = true
                            totalReclaimedBytes += candidate.bytes
                            mutatedProfiles.insert(profile.id)
                            outcomeLabel = "Moved to Trash"
                        }
                    case .toolAdapter:
                        // A tool's own cleaner bypasses the Trash too.
                        if effectiveMode != .guardedReclaim {
                            outcomeLabel = "Told you only. This cleaner needs Guarded Reclaim"
                        } else if let adapter = profile.action.adapter {
                            let summary = try executor.runToolAdapter(adapter, dryRun: false)
                            didExecute = true
                            totalReclaimedBytes += candidate.bytes
                            mutatedProfiles.insert(profile.id)
                            outcomeLabel = summary
                        }
                    }
                } catch {
                    let entry = SentinelDeadLetterEntry(
                        timestamp: now,
                        profileId: profile.id,
                        path: stdPath,
                        stage: .budgetReceipt,
                        reason: "Execution failed: \(error.localizedDescription)"
                    )
                    deadLetters.append(entry)
                    eventRecords.append(deadLetterEvent(entry))
                    continue
                }
            }

            let match = SentinelActionMatch(
                profileId: profile.id,
                profileName: profile.name,
                path: stdPath,
                bytes: candidate.bytes,
                fileCount: candidate.fileCount,
                effectiveMode: effectiveMode,
                actionKind: profile.action.kind,
                executed: didExecute,
                outcomeLabel: outcomeLabel
            )
            matched.append(match)
            eventRecords.append(SentinelEventRecord(
                timestamp: now,
                kind: dryRun ? "dry_run" : (didExecute ? "action" : "observe"),
                profileId: profile.id,
                path: stdPath,
                bytes: candidate.bytes,
                stage: .budgetReceipt,
                detail: outcomeLabel
            ))
        }

        if !dryRun {
            for pid in mutatedProfiles {
                await cooldownLedger.recordRun(forProfileId: pid, at: now)
            }
        }

        let volAfter = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")?.availableBytes ?? volBefore

        if !eventRecords.isEmpty {
            appendEvents(eventRecords)
        }
        if !matched.isEmpty {
            let status = dryRun ? "Dry Run" : (totalReclaimedBytes > 0 ? "Completed" : "Observed")
            let title = dryRun
                ? "Sentinel Dry-Run Simulation (\(matched.count) matches)"
                : (totalReclaimedBytes > 0 ? "Sentinel Guarded Reclaim (\(matched.count) items)" : "Sentinel Observe & Alert (\(matched.count) alerts)")
            appendHistoryReceipt(HistoryReceiptEntry(
                id: runId,
                timestamp: now,
                title: title,
                scope: "sentinel",
                reclaimedBytes: dryRun ? totalMatchedBytes : totalReclaimedBytes,
                itemCount: matched.count,
                freeBeforeBytes: volBefore,
                freeAfterBytes: volAfter,
                status: status
            ))
        }

        return SentinelPipelineOutcome(
            runId: runId,
            timestamp: now,
            dryRun: dryRun,
            globalMode: globalMode,
            matched: matched,
            deadLetters: deadLetters,
            totalMatchedBytes: totalMatchedBytes,
            totalReclaimedBytes: totalReclaimedBytes,
            totalMatchedFiles: totalMatchedFiles
        )
    }

    /// Adds recipe cleanups to the event log and the history the app shows.
    public func record(_ cleanups: [SentinelRecipeCleanup], now: Date = Date()) {
        guard !cleanups.isEmpty else { return }
        appendEvents(cleanups.map {
            SentinelEventRecord(
                timestamp: now, kind: $0.problems.isEmpty ? "action" : "dead_letter", profileId: $0.recipeId, path: "",
                bytes: $0.freedBytes, stage: .budgetReceipt,
                detail: $0.problems.isEmpty ? "Recipe cleaned" : $0.problems.prefix(5).joined(separator: " "))
        })
        let free = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")?.availableBytes ?? 0
        for cleanup in cleanups {
            appendHistoryReceipt(HistoryReceiptEntry(
                id: "srecipe_\(UUID().uuidString.lowercased())", timestamp: now,
                title: "Sentinel cleaned \(cleanup.recipeName)", scope: "sentinel", reclaimedBytes: cleanup.freedBytes,
                itemCount: 1, freeBeforeBytes: free - cleanup.freedBytes, freeAfterBytes: free,
                status: cleanup.problems.isEmpty ? "Completed" : "Completed with errors"))
        }
    }

    public func readRecentEvents(limit: Int = 100) -> [SentinelEventRecord] {
        guard let text = try? String(contentsOf: eventsLogURL, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let lines = text.split(whereSeparator: \.isNewline)
        var out: [SentinelEventRecord] = []
        for line in lines.suffix(max(1, limit)).reversed() {
            if let data = String(line).data(using: .utf8),
               let rec = try? decoder.decode(SentinelEventRecord.self, from: data) {
                out.append(rec)
            }
        }
        return out
    }

    // MARK: - Private Matching & Persistence Helpers

    private func matchProfile(
        for candidate: SentinelCandidate,
        stdPath: String,
        profiles: [SentinelJobProfile],
        rehearsal: Bool,
        now: Date
    ) -> SentinelJobProfile? {
        for profile in profiles {
            if profile.action.kind == .pruneGitWorktrees,
               !LinkedWorktreeDiscovery.isStandaloneDirectory(stdPath) { continue }

            let excluded = profile.guards.excludeGlobs.contains { glob in
                SentinelGlobMatcher.matches(path: stdPath, glob: glob, homeDirectory: homeDirectory)
            }
            if excluded { continue }

            if profile.guards.minAgeHours > 0, profile.action.kind.isMutating {
                let ageSeconds = now.timeIntervalSince(candidate.modifiedAt)
                if ageSeconds < Double(profile.guards.minAgeHours * 3600) {
                    continue
                }
            }

            for trigger in profile.triggers
            where trigger.isReached(by: candidate, rehearsal: rehearsal, now: now) {
                if let glob = trigger.pathGlob, !glob.isEmpty {
                    if SentinelGlobMatcher.matches(path: stdPath, glob: glob, homeDirectory: homeDirectory) {
                        return profile
                    }
                } else if trigger.kind == candidate.source {
                    return profile
                }
            }
        }
        return nil
    }

    private func isKeptPath(_ stdPath: String, keepPaths: [String]) -> Bool {
        for rawKeep in keepPaths {
            let stdKeep = URL(fileURLWithPath: rawKeep).standardizedFileURL.path
            if stdPath == stdKeep || stdPath.hasPrefix(stdKeep + "/") {
                return true
            }
        }
        return false
    }

    private func deadLetterEvent(_ entry: SentinelDeadLetterEntry) -> SentinelEventRecord {
        SentinelEventRecord(
            timestamp: entry.timestamp,
            kind: "dead_letter",
            profileId: entry.profileId,
            path: entry.path,
            bytes: 0,
            stage: entry.stage,
            detail: entry.reason
        )
    }

    private func appendEvents(_ records: [SentinelEventRecord]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: eventsLogURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        var payload = Data()
        for rec in records {
            if let line = try? encoder.encode(rec) {
                payload.append(line)
                payload.append(0x0A)
            }
        }
        guard !payload.isEmpty else { return }

        if fm.fileExists(atPath: eventsLogURL.path),
           let handle = try? FileHandle(forWritingTo: eventsLogURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: payload)
            try? handle.close()
        } else {
            try? payload.write(to: eventsLogURL, options: .atomic)
        }
    }

    private func appendHistoryReceipt(_ receipt: HistoryReceiptEntry) {
        let fm = FileManager.default
        var existing: [HistoryReceiptEntry] = []
        if let data = try? Data(contentsOf: historyFileURL),
           let decoded = try? JSONDecoder().decode([HistoryReceiptEntry].self, from: data) {
            existing = decoded
        }
        existing.insert(receipt, at: 0)
        var seen = Set<String>()
        let deduped = Array(existing.sorted { $0.timestamp > $1.timestamp }.filter { seen.insert($0.id).inserted }.prefix(100))
        try? fm.createDirectory(at: historyFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(deduped) {
            try? encoded.write(to: historyFileURL, options: .atomic)
        }
    }
}
