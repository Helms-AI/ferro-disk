import Darwin
import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
import FerroDiskSentinel
import Foundation

// MARK: - ferrodisk-sentinel Background Daemon (SMAppService.agent)

private let daemonVersion = BuildIdentity.version

private actor SentinelDaemonRuntime {
    private let startedAt = Date()
    private let profileStore: SentinelProfileStore
    private let serviceController: SentinelServiceController
    private let observer: SentinelObserver
    private let pipeline: SentinelGuardedPipeline
    private let simulator: SentinelDryRunSimulator
    private let powerProbe: DarwinPowerProbe
    private let alertDesk = SentinelAlertDesk(presenter: AppAlertPresenter())
    private let kqueueWatcher = SentinelKqueueWatcher()
    private let headlessWatcher = SentinelHeadlessWatcher()

    private var config: SentinelConfig
    private var profiles: [SentinelJobProfile] = []
    private var latestHeadroom: SentinelHeadroomStatus?
    private var pausedReason: String?
    private var lastWorktreeSweep: Date?
    private var isCheckingTrials = false
    private var isCleaning = false
    private var cleanup: Task<Void, Never>?
    private var lastRecipeCheck: Date?
    private let memoryStore: MachineMemoryStore
    private static let recipeCheckInterval: TimeInterval = 600
    private let playbookStore: SentinelPlaybookStore
    private static let worktreeSweepInterval: TimeInterval = 6 * 3_600

    init(homeDirectory: String = NSHomeDirectory()) {
        self.profileStore = SentinelProfileStore(homeDirectory: homeDirectory)
        self.serviceController = SentinelServiceController(profileStore: self.profileStore)
        self.observer = SentinelObserver(homeDirectory: homeDirectory)
        self.playbookStore = SentinelPlaybookStore(homeDirectory: homeDirectory)
        let memStore = MachineMemoryStore()
        self.memoryStore = memStore
        self.pipeline = SentinelGuardedPipeline(homeDirectory: homeDirectory, memoryStore: memStore)
        self.simulator = SentinelDryRunSimulator(homeDirectory: homeDirectory, memoryStore: memStore)
        self.powerProbe = DarwinPowerProbe()
        self.config = self.profileStore.loadConfig()
        self.profiles = self.profileStore.loadAll().profiles
    }

    func startWatchers() {
        reloadProfilesAndConfig()
        let appSupport = SentinelProfileStore.defaultAppSupportDirectory()
        let watchPaths = [
            appSupport.appendingPathComponent("indexes").path,
            appSupport.appendingPathComponent("screen-cache").path,
            profileStore.userDirectory.path,
            profileStore.pluginDirectory.path,
            profileStore.configURL.deletingLastPathComponent().path,
        ].filter { FileManager.default.fileExists(atPath: $0) }

        kqueueWatcher.watch(paths: watchPaths) { [weak self] _ in
            guard let self else { return }
            Task {
                await self.handleFilesystemChange()
            }
        }
    }

    func stopWatchers() {
        kqueueWatcher.stop()
        headlessWatcher.stop()
    }

    func reloadProfilesAndConfig() {
        config = profileStore.loadConfig()
        profiles = profileStore.loadAll().profiles
        let headlessRoots = SentinelObserver.deriveHeadlessWatchRoots(from: profiles)
        headlessWatcher.start(roots: headlessRoots) { [weak self] dirtyPaths in
            guard let self else { return }
            Task {
                await self.handleDirtyHeadlessPaths(dirtyPaths)
            }
        }
    }

    func runTick() async -> SentinelObservationReport {
        config = profileStore.loadConfig()
        latestHeadroom = await observer.readHeadroom()
        // A full disk matters most when the Mac is busy, so this comes before the pauses.
        if config.isEnabled { await alertDesk.reportLowSpace(latestHeadroom, profiles: profiles) }

        if config.pauseOnBattery && !powerProbe.isOnAcPower() {
            pausedReason = "Paused on battery power"
            return SentinelObservationReport(
                indexRevision: await observer.currentIndexRevision(),
                headroom: latestHeadroom,
                anomalies: [],
                screenCacheSignals: [],
                candidates: []
            )
        }
        let load1m = powerProbe.currentLoadAverage1m()
        if load1m > config.maxSystemLoad {
            pausedReason = String(format: "Paused under high CPU load (%.1f)", load1m)
            return SentinelObservationReport(
                indexRevision: await observer.currentIndexRevision(),
                headroom: latestHeadroom,
                anomalies: [],
                screenCacheSignals: [],
                candidates: []
            )
        }
        pausedReason = nil

        let report = await observer.observeLiveIndex(for: config.isEnabled ? profiles : [])
        latestHeadroom = report.headroom ?? latestHeadroom

        var candidates = report.candidates
        if config.isEnabled, lastWorktreeSweep.map({ Date().timeIntervalSince($0) >= Self.worktreeSweepInterval }) ?? true {
            lastWorktreeSweep = Date()
            candidates += await observer.sweepWorktrees(for: profiles)
        }
        if config.isEnabled && !candidates.isEmpty {
            let outcome = await pipeline.evaluate(
                candidates: candidates,
                profiles: profiles,
                globalMode: config.globalMode,
                dryRun: false
            )
            await alertDesk.report(outcome.matched)
        }
        if config.isEnabled {
            checkPlaybookTrials()
            await cleanRecipes()
        }
        return report
    }

    /// Checking hundreds of worktrees takes a while, so status requests must not wait for it.
    private func checkPlaybookTrials() {
        guard !isCheckingTrials else { return }
        isCheckingTrials = true
        Task.detached(priority: .background) { [playbookStore, observer, weak self] in
            playbookStore.checkDueTrials { observer.measurePlaybook($0) }
            await self?.finishedTrialCheck()
        }
    }

    /// Deleting a large cache takes minutes, so it runs apart from the other checks.
    private func cleanRecipes() async {
        guard config.globalMode == .guardedReclaim, !isCleaning,
              lastRecipeCheck.map({ Date().timeIntervalSince($0) >= Self.recipeCheckInterval }) ?? true else { return }
        isCleaning = true
        lastRecipeCheck = Date()
        let kept = await memoryStore.snapshot().preferences.filter { $0.sentiment == .keep }.map(\.path)
        cleanup = Task.detached(priority: .background) { [observer, pipeline, alertDesk, weak self] in
            let done = observer.cleanRecipes(mode: .guardedReclaim, keeping: kept)
            await pipeline.record(done)
            await alertDesk.report(done)
            await self?.finishedCleaning()
        }
    }

    private func finishedCleaning() { isCleaning = false }

    /// `--once` ends the process, so it waits for a cleanup that it started.
    func waitForCleanup() async { await cleanup?.value }

    private func finishedTrialCheck() { isCheckingTrials = false }

    func handleIpc(_ request: SentinelIpcRequest) async -> SentinelIpcResponse {
        switch request.method {
        case "sentinel.ping":
            return .success(id: request.id, payload: ["pong": "ok", "version": daemonVersion])
        case "sentinel.reload":
            reloadProfilesAndConfig()
            return .success(id: request.id, payload: [
                "reloaded": "true",
                "profile_count": "\(profiles.count)",
            ])
        case "sentinel.status":
            let status = await buildStatus()
            return .success(id: request.id, encodable: status)
        case "sentinel.simulate":
            let profileId = request.params?["profile_id"]
            let targetProfiles: [SentinelJobProfile]
            if let profileId, !profileId.isEmpty {
                targetProfiles = profiles.filter { $0.id == profileId }
            } else {
                targetProfiles = profiles
            }
            let summary = await simulator.simulate(
                profiles: targetProfiles,
                globalMode: config.globalMode,
                includeDisabled: profileId != nil
            )
            return .success(id: request.id, encodable: summary)
        case "sentinel.events":
            let limit = Int(request.params?["limit"] ?? "50") ?? 50
            let events = await pipeline.readRecentEvents(limit: limit)
            return .success(id: request.id, encodable: events)
        default:
            return .error(id: request.id, code: -32601, message: "Unknown method '\(request.method)'")
        }
    }

    func buildStatus() async -> SentinelDaemonStatus {
        let rev = await observer.currentIndexRevision()
        let anomalies = await observer.recentAnomalies()
        let headroom: SentinelHeadroomStatus?
        if let cached = latestHeadroom {
            headroom = cached
        } else {
            headroom = await observer.readHeadroom()
        }
        let pendingCount = readPendingProposalCount()
        return SentinelDaemonStatus(
            pid: Int(getpid()),
            rssBytes: SentinelServiceController.currentResidentBytes(),
            cpuPercent: 0.0,
            isEnabled: config.isEnabled,
            globalMode: config.globalMode,
            serviceStatus: serviceController.status(),
            indexRevision: rev,
            profileCount: profiles.count,
            enabledProfileCount: profiles.filter(\.enabled).count,
            pendingProposalCount: pendingCount,
            headroom: headroom,
            recentAnomalies: anomalies,
            uptimeSeconds: Int(Date().timeIntervalSince(startedAt)),
            pausedReason: pausedReason
        )
    }

    private func handleFilesystemChange() async {
        reloadProfilesAndConfig()
        _ = await runTick()
    }

    private func handleDirtyHeadlessPaths(_ paths: [String]) async {
        guard config.isEnabled else { return }
        let fm = FileManager.default
        let candidates: [SentinelCandidate] = paths.compactMap { path in
            guard let attrs = try? fm.attributesOfItem(atPath: path) else { return nil }
            let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date) ?? Date()
            return SentinelCandidate(path: path, bytes: bytes, fileCount: 1, modifiedAt: mtime, source: .pathWatch)
        }
        guard !candidates.isEmpty else { return }
        let outcome = await pipeline.evaluate(
            candidates: candidates,
            profiles: profiles,
            globalMode: config.globalMode,
            dryRun: false
        )
        await alertDesk.report(outcome.matched)
    }

    private func readPendingProposalCount() -> Int {
        let url = SentinelProfileStore.defaultAppSupportDirectory()
            .appendingPathComponent("sentinel-proposals.json")
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return 0
        }
        return raw.filter { ($0["state"] as? String) == "pending_approval" }.count
    }
}

@main
enum FerroDiskSentinelDaemonMain {
    static func main() async {
        SentinelServiceController.applyResourceBudget()

        var socketURL = SentinelIpcPaths.defaultSocketURL()
        var runOnce = false

        let args = CommandLine.arguments
        var i = 1
        while i < args.count {
            switch args[i] {
            case "--version":
                print("ferrodisk-sentinel \(daemonVersion)")
                return
            case "--once":
                runOnce = true
                i += 1
            case "--socket":
                if i + 1 < args.count {
                    socketURL = URL(fileURLWithPath: args[i + 1])
                    i += 2
                } else {
                    i += 1
                }
            default:
                i += 1
            }
        }

        let runtime = SentinelDaemonRuntime()
        if runOnce {
            _ = await runtime.runTick()
            await runtime.waitForCleanup()
            return
        }

        let server = SentinelIpcServer(socketURL: socketURL) { req in
            await runtime.handleIpc(req)
        }
        do {
            try server.start()
        } catch {
            fputs("ferrodisk-sentinel: failed to start IPC server: \(error.localizedDescription)\n", stderr)
            exit(1)
        }

        await runtime.startWatchers()
        _ = await runtime.runTick()

        // 60s headroom & periodic tick loop until SIGTERM/SIGINT
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let stopStream = AsyncStream<Void> { continuation in
            let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .background))
            let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global(qos: .background))
            termSrc.setEventHandler {
                termSrc.cancel()
                intSrc.cancel()
                continuation.finish()
            }
            intSrc.setEventHandler {
                termSrc.cancel()
                intSrc.cancel()
                continuation.finish()
            }
            termSrc.resume()
            intSrc.resume()
        }

        let ticker = Task.detached(priority: .background) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                _ = await runtime.runTick()
            }
        }

        for await _ in stopStream {}
        ticker.cancel()
        await runtime.stopWatchers()
        server.stop()
    }
}
