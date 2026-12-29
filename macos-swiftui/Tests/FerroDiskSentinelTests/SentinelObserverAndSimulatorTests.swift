import FerroDiskAcp
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelObserverAndSimulatorTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-sentinel-pr2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testIndexDiffComputesByteAndInodeVelocityAndPersistsBaseline() async throws {
        let baselineURL = tempRoot.appendingPathComponent("sentinel-baseline.json")
        let screenCacheDir = tempRoot.appendingPathComponent("screen-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: screenCacheDir, withIntermediateDirectories: true)

        let observer = SentinelObserver(
            baselineURL: baselineURL,
            screenCacheDirectory: screenCacheDir,
            homeDirectory: tempRoot.path
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(3600) // +1 hour

        let sliceA0 = IndexedFolderSlice(
            name: "chrome-clones",
            path: "/Users/test/Library/Caches/chrome-clones",
            bytes: 100_000_000,
            isDirectory: true,
            fileCount: 500,
            dirCount: 50
        )
        let firstReport = await observer.observeSlices(
            [sliceA0],
            indexRevision: 10,
            now: t0
        )
        XCTAssertEqual(firstReport.indexRevision, 10)
        XCTAssertTrue(firstReport.anomalies.isEmpty, "Initial baseline snapshot must not emit false anomalies")
        XCTAssertTrue(FileManager.default.fileExists(atPath: baselineURL.path))

        // Revision 11: +6 GiB and +60,000 inodes in 1 hour -> triggers runaway anomaly
        let sliceA1 = IndexedFolderSlice(
            name: "chrome-clones",
            path: "/Users/test/Library/Caches/chrome-clones",
            bytes: 100_000_000 + 6_442_450_944,
            isDirectory: true,
            fileCount: 55_500,
            dirCount: 5_050
        )
        let secondReport = await observer.observeSlices(
            [sliceA1],
            indexRevision: 11,
            now: t1
        )
        XCTAssertEqual(secondReport.indexRevision, 11)
        XCTAssertEqual(secondReport.anomalies.count, 1)
        let anomaly = try XCTUnwrap(secondReport.anomalies.first)
        XCTAssertEqual(anomaly.path, sliceA1.path)
        XCTAssertGreaterThanOrEqual(anomaly.deltaBytes, 6_000_000_000)
        XCTAssertEqual(anomaly.deltaInodes, 60_000)
        XCTAssertGreaterThanOrEqual(anomaly.bytesPerHour, 6_000_000_000)
        XCTAssertGreaterThanOrEqual(anomaly.inodesPerHour, 60_000)
        XCTAssertEqual(anomaly.severity, "critical")

        // Same revision again -> zero redundant diffing
        let sameRevReport = await observer.observeSlices(
            [sliceA1],
            indexRevision: 11,
            now: t1.addingTimeInterval(60)
        )
        XCTAssertTrue(sameRevReport.anomalies.isEmpty)
    }

    func testHeadroomTierClassificationAndScreenCacheDetection() async throws {
        let screenCacheDir = tempRoot.appendingPathComponent("screen-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: screenCacheDir, withIntermediateDirectories: true)
        try "{\"ok\":true}".write(
            to: screenCacheDir.appendingPathComponent("storage_cleanup.json"),
            atomically: true,
            encoding: .utf8
        )
        try "{\"ok\":true}".write(
            to: screenCacheDir.appendingPathComponent("files_large.json"),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertEqual(SentinelHeadroomTier.classify(freePercent: 22.0), .healthy)
        XCTAssertEqual(SentinelHeadroomTier.classify(freePercent: 12.0), .warning)
        XCTAssertEqual(SentinelHeadroomTier.classify(freePercent: 7.5), .critical)
        XCTAssertEqual(SentinelHeadroomTier.classify(freePercent: 3.2), .emergency)

        let observer = SentinelObserver(
            baselineURL: tempRoot.appendingPathComponent("baseline.json"),
            screenCacheDirectory: screenCacheDir,
            homeDirectory: tempRoot.path
        )
        let signals = await observer.detectChangedScreenCaches()
        XCTAssertEqual(Set(signals.map(\.screenId)), Set(["storage_cleanup", "files_large"]))

        // Unchanged on second poll -> empty
        let second = await observer.detectChangedScreenCaches()
        XCTAssertTrue(second.isEmpty)
    }

    func testDryRunSimulatorResolvesGlobsRespectsExclusionsAndNeverMutatesDisk() async throws {
        let fakeHome = tempRoot.appendingPathComponent("home", isDirectory: true)
        let snapDir = fakeHome.appendingPathComponent(".config/bytedesk-prod", isDirectory: true)
        let trialSnap = snapDir.appendingPathComponent("trial-2026", isDirectory: true)
        let secretsDir = snapDir.appendingPathComponent("secrets-prod", isDirectory: true)
        try FileManager.default.createDirectory(at: trialSnap, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: secretsDir, withIntermediateDirectories: true)

        let oldDate = Date().addingTimeInterval(-100 * 3600)
        let payload = trialSnap.appendingPathComponent("dump.bin")
        try Data(repeating: 0x55, count: 8192).write(to: payload)
        try Data(repeating: 0x77, count: 1024).write(to: secretsDir.appendingPathComponent("api.key"))
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: trialSnap.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: secretsDir.path)

        let profile = SentinelJobProfile(
            id: "bytedesk-sim-test",
            name: "ByteDesk Sim Test",
            category: .snapshots,
            enabled: true,
            priority: 10,
            mode: .autoTrash,
            origin: .user,
            triggers: [
                SentinelTrigger(kind: .pathWatch, pathGlob: "~/.config/bytedesk-*/{trial-*,secrets*}"),
            ],
            guards: SentinelGuards(
                minAgeHours: 24,
                requireGitCleanMerged: false,
                requireNoOpenHandles: false,
                requireOnAcPower: false,
                excludeGlobs: ["~/.config/bytedesk-*/secrets*"]
            ),
            action: SentinelAction(kind: .trashPaths),
            budget: .default
        )

        let memStore = MachineMemoryStore(
            persistenceURL: tempRoot.appendingPathComponent("mem.json"),
            learnedRulesTomlURL: tempRoot.appendingPathComponent("learned.toml")
        )
        let simulator = SentinelDryRunSimulator(
            homeDirectory: fakeHome.standardizedFileURL.path,
            memoryStore: memStore,
            historyFileURL: tempRoot.appendingPathComponent("history.json"),
            eventsLogURL: tempRoot.appendingPathComponent("events.jsonl")
        )

        let summary = await simulator.simulate(
            profiles: [profile],
            globalMode: .autoTrash
        )
        XCTAssertTrue(summary.outcome.dryRun)
        XCTAssertEqual(summary.outcome.matched.count, 1)
        XCTAssertEqual(summary.outcome.matched[0].path, trialSnap.standardizedFileURL.path)
        XCTAssertGreaterThanOrEqual(summary.outcome.totalMatchedBytes, 8192)
        // Must NEVER mutate disk during simulation
        XCTAssertTrue(FileManager.default.fileExists(atPath: payload.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secretsDir.path))
    }

    func testHeadlessWatchRootDerivationExtractsStaticPrefixesOnly() {
        let profiles = [
            SentinelJobProfile(
                id: "p1",
                name: "P1",
                category: .caches,
                enabled: true,
                triggers: [SentinelTrigger(kind: .pathWatch, pathGlob: "~/Library/Caches/foo-*")],
                action: SentinelAction(kind: .notifyOnly)
            ),
            SentinelJobProfile(
                id: "p2-disabled",
                name: "P2",
                category: .caches,
                enabled: false,
                triggers: [SentinelTrigger(kind: .pathWatch, pathGlob: "~/Library/Logs/*")],
                action: SentinelAction(kind: .notifyOnly)
            ),
        ]
        let roots = SentinelObserver.deriveHeadlessWatchRoots(
            from: profiles,
            homeDirectory: "/Users/tester"
        )
        XCTAssertEqual(roots, ["/Users/tester/Library/Caches"])
    }
}
