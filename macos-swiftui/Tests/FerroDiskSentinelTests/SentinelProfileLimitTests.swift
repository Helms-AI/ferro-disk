import FerroDiskAcp
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelProfileLimitTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let gigabyte: Int64 = 1_073_741_824
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-sentinel-limits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private var cache: URL { home.appendingPathComponent("Library/Caches/go-build", isDirectory: true) }

    // MARK: Size history

    func testGrowthCountsOnlyWhatHappenedInsideTheWindow() throws {
        var history = SentinelSizeHistory()
        history.record(bytes: 10 * gigabyte, inodes: 100, at: start)
        history.record(bytes: 14 * gigabyte, inodes: 200, at: start.addingTimeInterval(3 * 3_600))
        history.record(bytes: 16 * gigabyte, inodes: 250, at: start.addingTimeInterval(3.5 * 3_600))
        let now = start.addingTimeInterval(3.5 * 3_600)

        XCTAssertEqual(history.growth(withinHours: 1, now: now), SentinelGrowth(bytes: 2 * gigabyte, inodes: 50))
        XCTAssertEqual(history.growth(withinHours: 24, now: now), SentinelGrowth(bytes: 6 * gigabyte, inodes: 150))
    }

    func testAFolderThatSatStillStillHasABaseline() throws {
        var history = SentinelSizeHistory()
        for hour in 0...10 {
            history.record(bytes: gigabyte, inodes: 1, at: start.addingTimeInterval(Double(hour) * 3_600))
        }
        let now = start.addingTimeInterval(10.2 * 3_600)
        history.record(bytes: 9 * gigabyte, inodes: 1, at: now)
        XCTAssertEqual(history.growth(withinHours: 1, now: now)?.bytes, 8 * gigabyte)
        XCTAssertEqual(history.runs.count, 2, "Unchanged sizes must not add entries")
    }

    func testAGapInMeasurementIsNotGrowthInTheWindow() {
        var history = SentinelSizeHistory()
        history.record(bytes: gigabyte, inodes: 1, at: start)
        let now = start.addingTimeInterval(48 * 3_600)
        history.record(bytes: 90 * gigabyte, inodes: 1, at: now)
        XCTAssertEqual(history.growth(withinHours: 1, now: now)?.bytes, 0)
    }

    func testShrinkingIsNotGrowthAndOldEntriesAreThinnedOut() {
        var history = SentinelSizeHistory()
        for minute in 0..<(60 * 24 * 3) {
            history.record(
                bytes: Int64(minute) * 1_000, inodes: 1, at: start.addingTimeInterval(Double(minute) * 60))
        }
        XCTAssertLessThan(history.runs.count, 400)
        let now = start.addingTimeInterval(60 * 60 * 24 * 3)
        history.record(bytes: 0, inodes: 0, at: now)
        XCTAssertEqual(history.growth(withinHours: 24, now: now), SentinelGrowth(bytes: 0, inodes: 0))
    }

    // MARK: Limits

    func testGrowthLimitHoldsUntilItIsReached() async {
        let profile = watch(SentinelTrigger(
            kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", minGrowthMB: 5_120, windowHours: 1))
        let small = await alerts(profile, candidate(bytes: 20 * gigabyte, grewBy: gigabyte))
        let large = await alerts(profile, candidate(bytes: 20 * gigabyte, grewBy: 6 * gigabyte))
        XCTAssertEqual(small, [])
        XCTAssertEqual(large, [cache.path])
    }

    func testGrowthThatNobodyMeasuredDoesNotCount() async {
        let profile = watch(SentinelTrigger(
            kind: .pathWatch, pathGlob: "~/Library/Caches/go-build", minGrowthMB: 1, windowHours: 1))
        let found = await alerts(profile, SentinelCandidate(path: cache.path, bytes: 20 * gigabyte))
        XCTAssertEqual(found, [])
    }

    func testSizeLimitFiresForAFolderThatIsNotGrowing() async {
        let profile = watch(SentinelTrigger(
            kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", aboveSizeMB: 40_960))
        let under = await alerts(profile, candidate(bytes: 39 * gigabyte, grewBy: 0))
        let over = await alerts(profile, candidate(bytes: 41 * gigabyte, grewBy: 0))
        XCTAssertEqual(under, [])
        XCTAssertEqual(over, [cache.path])
    }

    func testAnUnchangedFolderNeedsASizeLimitToMatch() async {
        let profile = watch(SentinelTrigger(kind: .indexDelta, pathGlob: "~/Library/Caches/go-build"))
        let found = await alerts(profile, candidate(bytes: 41 * gigabyte, grewBy: 0))
        XCTAssertEqual(found, [])
    }

    func testSizeLimitSurvivesTheProfileFile() throws {
        let profile = watch(SentinelTrigger(
            kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", aboveSizeMB: 40_960))
        let copy = try SentinelTomlCodec.decode(SentinelTomlCodec.encode(profile))
        XCTAssertEqual(copy.triggers.first?.aboveSizeMB, 40_960)
    }

    // MARK: Watch-only profiles

    func testBusyMacAgeAndRunCapsDoNotSilenceAWatchOnlyProfile() async {
        let profile = watch(
            SentinelTrigger(kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", aboveSizeMB: 1_024),
            guards: SentinelGuards(minAgeHours: 72, requireNoOpenHandles: true),
            budget: SentinelBudget(maxBytesPerRun: gigabyte, maxFilesPerRun: 1, cooldownMinutes: 60))
        let found = await alerts(profile, candidate(bytes: 171 * gigabyte, grewBy: 0), busy: ["go"])
        XCTAssertEqual(found, [cache.path])
    }

    func testCleaningStillWaitsForBuilds() async {
        var profile = watch(SentinelTrigger(
            kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", aboveSizeMB: 1_024))
        profile.action = SentinelAction(kind: .trashPaths)
        profile.mode = .autoTrash
        let found = await alerts(profile, candidate(bytes: 171 * gigabyte, grewBy: 0), busy: ["go"])
        XCTAssertEqual(found, [])
    }

    func testACleanerThatDeletesForGoodNeedsGuardedReclaim() async {
        var profile = watch(SentinelTrigger(kind: .pathWatch, pathGlob: home.path + "/**", aboveSizeMB: 1))
        profile.action = SentinelAction(kind: .toolAdapter, adapter: .brewCleanup)
        profile.guards.minAgeHours = 0
        profile.mode = .inherit
        for (mode, runs) in [(SentinelGlobalMode.observeOnly, false), (.autoTrash, false), (.guardedReclaim, true)] {
            let outcome = await makePipeline(busy: [], executor: CleanerOnlyExecutor()).evaluate(
                candidates: [candidate(bytes: 50_000_000, grewBy: 0)], profiles: [profile], globalMode: mode, dryRun: false, now: start)
            XCTAssertEqual(outcome.matched.map(\.executed), [runs], mode.rawValue)
        }
    }

    func testATrySaysWhetherTheJobWouldActOrOnlyTell() async {
        var profile = watch(SentinelTrigger(kind: .pathWatch, pathGlob: home.path + "/**", aboveSizeMB: 1))
        profile.mode = .inherit
        func outcome(_ mode: SentinelGlobalMode) async -> [String] {
            await makePipeline(busy: []).evaluate(
                candidates: [candidate(bytes: 50_000_000, grewBy: 0)], profiles: [profile], globalMode: mode, dryRun: true, now: start
            ).matched.map(\.outcomeLabel)
        }
        var labels = await outcome(.guardedReclaim)
        XCTAssertEqual(labels, ["It would tell you about this"])
        profile.action = SentinelAction(kind: .trashPaths)
        labels = await outcome(.autoTrash)
        XCTAssertEqual(labels, ["It would act on this"])
        labels = await outcome(.observeOnly)
        XCTAssertEqual(labels, ["It would tell you about this"])
        profile.action = SentinelAction(kind: .toolAdapter, adapter: .brewCleanup)
        labels = await outcome(.autoTrash)
        XCTAssertEqual(labels, ["It would tell you about this"])
    }

    func testAnAlertIsNotRepeatedDuringTheCooldown() async {
        let profile = watch(SentinelTrigger(
            kind: .indexDelta, pathGlob: "~/Library/Caches/go-build", aboveSizeMB: 1_024))
        let pipeline = makePipeline(busy: [])
        var counts: [Int] = []
        for minutes in [0.0, 1, 59, 61] {
            let outcome = await pipeline.evaluate(
                candidates: [candidate(bytes: 41 * gigabyte, grewBy: 0)], profiles: [profile],
                globalMode: .observeOnly, dryRun: false, now: start.addingTimeInterval(minutes * 60))
            counts.append(outcome.matched.count)
        }
        XCTAssertEqual(counts, [1, 0, 0, 1])
    }

    func testTheLiveProbeKnowsGoBuildsAndIgnoresTail() {
        XCTAssertTrue(DarwinProcessProbe.guardedBuildNames.contains("go"))
        XCTAssertFalse(DarwinProcessProbe.guardedBuildNames.contains("tail"))
    }

    // MARK: Observer

    func testObserverRemembersSizesAcrossRestartsAndReportsIdleFolders() async throws {
        func observer() -> SentinelObserver {
            SentinelObserver(
                baselineURL: home.appendingPathComponent("baseline.json"),
                screenCacheDirectory: home.appendingPathComponent("screens"),
                sizeHistoryURL: home.appendingPathComponent("sizes.json"), homeDirectory: home.path)
        }
        func slice(_ bytes: Int64) -> IndexedFolderSlice {
            IndexedFolderSlice(
                name: "go-build", path: cache.path, bytes: bytes, isDirectory: true, fileCount: 1, dirCount: 1)
        }
        let new = await observer().observeSlices([slice(gigabyte)], indexRevision: 1, now: start)
        XCTAssertEqual(new.candidates.map(\.hasGrown), [false], "A folder can be over its size limit at first sight")
        let later = start.addingTimeInterval(1_800)
        let grown = await observer().observeSlices([slice(7 * gigabyte)], indexRevision: 2, now: later)
        let first = try XCTUnwrap(grown.candidates.first)
        XCTAssertTrue(first.hasGrown)
        XCTAssertEqual(first.sizeHistory?.growth(withinHours: 1, now: later)?.bytes, 6 * gigabyte)

        let idle = await observer().observeSlices(
            [slice(7 * gigabyte)], indexRevision: 3, now: later.addingTimeInterval(60))
        XCTAssertEqual(idle.candidates.map(\.hasGrown), [false])
    }

    // MARK: Notifications

    func testFindingsBecomeOnePlainNotification() async {
        let presenter = RecordingPresenter()
        let desk = SentinelAlertDesk(presenter: presenter)
        await desk.report([match("go-build", 41 * gigabyte)], now: start)
        await desk.report([match("a", 3 * gigabyte), match("b", 2 * gigabyte)], now: start)
        await desk.report([], now: start)
        XCTAssertEqual(presenter.alerts.count, 2)
        XCTAssertEqual(presenter.alerts.first?.title, "Cache watch")
        XCTAssertTrue(presenter.alerts.first?.body.contains("go-build") == true)
        XCTAssertTrue(presenter.alerts.last?.body.contains("2 folders") == true)
    }

    func testLowSpaceAlertsOncePerCooldownAndOnlyBelowTheLimit() async {
        let presenter = RecordingPresenter()
        let desk = SentinelAlertDesk(presenter: presenter)
        var profile = watch(SentinelTrigger(kind: .headroom, headroomBelowPercent: 15))
        func space(_ percent: Int64) -> SentinelHeadroomStatus {
            SentinelHeadroomStatus(
                mountPoint: "/", volumeName: "Macintosh HD", totalBytes: 100 * gigabyte,
                availableBytes: percent * gigabyte)
        }
        await desk.reportLowSpace(space(20), profiles: [profile], now: start)
        XCTAssertEqual(presenter.alerts.count, 0)
        await desk.reportLowSpace(space(4), profiles: [profile], now: start)
        await desk.reportLowSpace(space(4), profiles: [profile], now: start.addingTimeInterval(600))
        XCTAssertEqual(presenter.alerts.count, 1)
        await desk.reportLowSpace(space(4), profiles: [profile], now: start.addingTimeInterval(3_700))
        XCTAssertEqual(presenter.alerts.count, 2)
        profile.enabled = false
        await desk.reportLowSpace(space(4), profiles: [profile], now: start.addingTimeInterval(9_000))
        XCTAssertEqual(presenter.alerts.count, 2)
    }

    // MARK: Helpers

    private func watch(
        _ trigger: SentinelTrigger, guards: SentinelGuards = SentinelGuards(minAgeHours: 0, requireNoOpenHandles: false),
        budget: SentinelBudget = SentinelBudget(maxBytesPerRun: 0, maxFilesPerRun: 0, cooldownMinutes: 60)
    ) -> SentinelJobProfile {
        SentinelJobProfile(
            schemaVersion: 1, id: "cache-watch", name: "Cache watch", category: .caches, enabled: true, priority: 10,
            mode: .observeOnly, origin: .user, triggers: [trigger], guards: guards,
            action: SentinelAction(kind: .notifyOnly), budget: budget, configUi: [])
    }

    private func candidate(bytes: Int64, grewBy growth: Int64) -> SentinelCandidate {
        var history = SentinelSizeHistory()
        history.record(bytes: bytes - growth, inodes: 1, at: start.addingTimeInterval(-1_800))
        history.record(bytes: bytes, inodes: 1, at: start)
        return SentinelCandidate(
            path: cache.path, bytes: bytes, modifiedAt: start, source: .indexDelta, sizeHistory: history,
            hasGrown: growth > 0)
    }

    private func match(_ name: String, _ bytes: Int64) -> SentinelActionMatch {
        SentinelActionMatch(
            profileId: "cache-watch", profileName: "Cache watch", path: "/tmp/\(name)", bytes: bytes, fileCount: 1,
            effectiveMode: .observeOnly, actionKind: .notifyOnly, executed: false, outcomeLabel: "Observed (Alert Only)")
    }

    private func makePipeline(
        busy: [String], executor: any SentinelFileExecutor = RefusingExecutor()
    ) -> SentinelGuardedPipeline {
        SentinelGuardedPipeline(
            homeDirectory: home.path,
            memoryStore: MachineMemoryStore(
                persistenceURL: home.appendingPathComponent("memory.json"),
                learnedRulesTomlURL: home.appendingPathComponent("rules.toml")),
            processProbe: BusyProbe(names: busy), executor: executor,
            historyFileURL: home.appendingPathComponent("history.json"),
            eventsLogURL: home.appendingPathComponent("events.jsonl"))
    }

    private func alerts(
        _ profile: SentinelJobProfile, _ candidate: SentinelCandidate, busy: [String] = []
    ) async -> [String] {
        await makePipeline(busy: busy).evaluate(
            candidates: [candidate], profiles: [profile], globalMode: .guardedReclaim, dryRun: false, now: start
        ).matched.map(\.path)
    }
}

private struct BusyProbe: SentinelProcessProbe {
    let names: [String]
    func openHandleHolder(forPath path: String) -> String? { names.first }
    func activeBuildProcesses() -> [String] { names }
    func runningPrograms(named names: Set<String>) -> [String] { [] }
    func hasMountedDiskImage(underPath path: String) -> Bool { false }
}

private struct RefusingExecutor: SentinelFileExecutor {
    struct Refused: Error {}
    func trashItem(atPath path: String) throws { throw Refused() }
    func unlinkCacheItem(atPath path: String) throws { throw Refused() }
    func removeLinkedWorktree(atPath path: String) throws { throw Refused() }
    func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String { throw Refused() }
}

private struct CleanerOnlyExecutor: SentinelFileExecutor {
    func trashItem(atPath path: String) throws { throw RefusingExecutor.Refused() }
    func unlinkCacheItem(atPath path: String) throws { throw RefusingExecutor.Refused() }
    func removeLinkedWorktree(atPath path: String) throws { throw RefusingExecutor.Refused() }
    func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String { "Cleaned" }
}

private final class RecordingPresenter: SentinelAlertPresenter, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [SentinelAlert] = []
    var alerts: [SentinelAlert] { lock.withLock { stored } }
    func present(_ alert: SentinelAlert) { lock.withLock { stored.append(alert) } }
}
