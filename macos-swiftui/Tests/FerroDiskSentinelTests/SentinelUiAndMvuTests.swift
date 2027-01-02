import FerroDiskAcp
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelUiAndMvuTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-sentinel-pr5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Event Log Reader (Actions + Dead-Letter Separation)

    func testEventLogStoreReadsReverseChronologicalAndSurvivesCorruptLines() throws {
        let logURL = tempRoot.appendingPathComponent("sentinel-events.jsonl")
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(120)
        let t3 = t2.addingTimeInterval(120)

        let ev1 = SentinelEventRecord(
            id: "ev_1",
            timestamp: t1,
            kind: "dry_run",
            profileId: "dev-cache-hygiene",
            path: "/tmp/demo-cache",
            bytes: 4_096,
            stage: .budgetReceipt,
            detail: "Simulated cache cleanup"
        )
        let ev2 = SentinelEventRecord(
            id: "ev_2",
            timestamp: t2,
            kind: "dead_letter",
            profileId: "worktree-janitor",
            path: "/Users/test/.worktrees/dirty",
            bytes: 0,
            stage: .gitSafety,
            detail: "Blocked dirty worktree"
        )
        let ev3 = SentinelEventRecord(
            id: "ev_3",
            timestamp: t3,
            kind: "action",
            profileId: "dev-cache-hygiene",
            path: "/tmp/old-cache",
            bytes: 8_192,
            stage: .budgetReceipt,
            detail: "Moved to Trash"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let lines = [
            String(decoding: try encoder.encode(ev1), as: UTF8.self),
            "{not valid json at all",
            String(decoding: try encoder.encode(ev2), as: UTF8.self),
            String(decoding: try encoder.encode(ev3), as: UTF8.self),
        ].joined(separator: "\n") + "\n"
        try lines.write(to: logURL, atomically: true, encoding: .utf8)

        let all = SentinelEventLogStore.readRecentEvents(from: logURL, limit: 10)
        XCTAssertEqual(all.map(\.id), ["ev_3", "ev_2", "ev_1"])

        let deadLetters = SentinelEventLogStore.filterEvents(all, category: .deadLetters)
        XCTAssertEqual(deadLetters.map(\.id), ["ev_2"])

        let actions = SentinelEventLogStore.filterEvents(all, category: .actionsAndDryRuns)
        XCTAssertEqual(actions.map(\.id), ["ev_3", "ev_1"])
    }

    // MARK: - 2. Human-Readable Enum Labels for Generative UI Controls

    func testConfigFieldFormatterMapsAllRawSlugsToHumanLabels() {
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "observe_only", keyPath: "mode"),
            "Observe & Alert"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "auto_trash", keyPath: "mode"),
            "Auto-Trash Safe"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "guarded_reclaim", keyPath: "mode"),
            "Guarded Reclaim"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "brew_cleanup", keyPath: "action.adapter"),
            "Homebrew Cache Cleanup"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "temp_inodes", keyPath: "category"),
            "Temp & Inode Pressure"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "trash_paths", keyPath: "action.kind"),
            "Move to Trash"
        )
        XCTAssertEqual(
            SentinelConfigFieldFormatter.displayLabel(forRawValue: "", keyPath: "action.adapter"),
            "None"
        )
    }

    // MARK: - 3. Two-Way Draft Editor Session (Form <-> TOML + Live Dry-Run Preview)

    func testDraftEditorSessionSyncsFormAndTomlAndEvaluatesLiveDryRunPreview() async throws {
        let targetDir = tempRoot.appendingPathComponent("Library/Caches/demo-snap", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let payload = targetDir.appendingPathComponent("blob.bin")
        try Data(repeating: 0x2A, count: 16_384).write(to: payload)
        let oldDate = Date().addingTimeInterval(-96 * 3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: targetDir.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: payload.path)

        let base = SentinelJobProfile(
            id: "demo-snap-guard",
            name: "Demo Snap Guard",
            category: .snapshots,
            enabled: true,
            priority: 45,
            mode: .observeOnly,
            origin: .genUi,
            triggers: [
                SentinelTrigger(
                    kind: .pathWatch,
                    pathGlob: "~/Library/Caches/demo-*",
                    minGrowthMB: 1024,
                    windowHours: 24
                ),
            ],
            guards: SentinelGuards(
                minAgeHours: 24,
                requireGitCleanMerged: false,
                requireNoOpenHandles: false,
                requireOnAcPower: false,
                excludeGlobs: []
            ),
            action: SentinelAction(kind: .notifyOnly),
            budget: .default,
            configUi: []
        )
        var initial = base
        initial.configUi = SentinelGenUiProfileBuilder.defaultConfigUi(for: base)

        var session = try SentinelDraftEditorSession(profile: initial, homeDirectory: tempRoot.path)
        XCTAssertTrue(session.tomlText.contains("id = \"demo-snap-guard\""))

        // Update via key-path binder -> TOML updates automatically.
        try session.applyFieldValue(.int(168), at: "guards.min_age_hours")
        XCTAssertEqual(session.profile.guards.minAgeHours, 168)
        XCTAssertTrue(session.tomlText.contains("min_age_hours = 168"))

        // Reject shell injection via raw TOML edit (fail closed, profile unchanged).
        let badToml = session.tomlText + "\nshell = \"rm -rf ~\"\n"
        XCTAssertThrowsError(try session.applyRawToml(badToml))
        XCTAssertEqual(session.profile.guards.minAgeHours, 168)

        // Valid raw TOML edit updates structured profile cleanly.
        let editedToml = session.tomlText.replacingOccurrences(of: "min_age_hours = 168", with: "min_age_hours = 48")
        try session.applyRawToml(editedToml)
        XCTAssertEqual(session.profile.guards.minAgeHours, 48)

        // Live dry-run preview finds the old directory without mutating disk.
        let simulator = SentinelDryRunSimulator(
            homeDirectory: tempRoot.path,
            memoryStore: MachineMemoryStore(
                persistenceURL: tempRoot.appendingPathComponent("mem.json"),
                learnedRulesTomlURL: tempRoot.appendingPathComponent("learned.toml")
            ),
            processProbe: StubNoOpenHandlesProbe(),
            gitProbe: StubNonGitProbe(),
            powerProbe: StubAcPowerProbe()
        )
        let preview = await session.runPreview(using: simulator, globalMode: .observeOnly)
        XCTAssertEqual(preview.outcome.matched.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: payload.path))
    }

    // MARK: - 4. Source Contract Checks (5th Pillar, Zero Native Controls, Pure-Ferro MVU Sync)

    func testSwiftUiAndFerroMvuExposeFifthSentinelPillarWithZeroNativeForbiddenControls() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let appSwift = try String(
            contentsOf: repoRoot.appendingPathComponent("macos-swiftui/Sources/FerroDisk/FerroDiskApp.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(appSwift.contains("pillarButton(\"Sentinel\", \"sentinel\", defaultScreen: \"sentinel_overview\")"))
        XCTAssertTrue(appSwift.contains("sentinel_overview"))
        XCTAssertTrue(appSwift.contains("sentinel_profiles"))
        XCTAssertTrue(appSwift.contains("sentinel_proposals"))
        XCTAssertTrue(appSwift.contains("sentinel_activity"))

        let screensSentinel = try String(
            contentsOf: repoRoot.appendingPathComponent("macos-swiftui/Sources/FerroDisk/ScreensSentinel.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(screensSentinel.contains("WKWebView"), "Sentinel UI must use zero WebView")
        XCTAssertFalse(screensSentinel.contains("WebKit"), "Sentinel UI must not import WebKit")
        XCTAssertNil(
            screensSentinel.range(of: #"\bPicker\s*\("#, options: .regularExpression),
            "Use ThemedMenuPicker/ThemedSegmentedControl, never native Picker"
        )
        XCTAssertNil(
            screensSentinel.range(of: #"\bMenu\s*\("#, options: .regularExpression),
            "Use ThemedMenuPicker, never native Menu"
        )
        XCTAssertNil(
            screensSentinel.range(of: #"\bToggle\s*\("#, options: .regularExpression),
            "Use ThemedSwitch, never native Toggle"
        )
        XCTAssertFalse(screensSentinel.contains("NSMenu"), "Never use NSMenu")
        XCTAssertTrue(screensSentinel.contains("ThemedSwitch"))
        XCTAssertTrue(screensSentinel.contains("ThemedSegmentedControl"))
        XCTAssertTrue(screensSentinel.contains("ThemedMenuPicker"))
        XCTAssertTrue(screensSentinel.contains("Try without changes"))

        let mainFerro = try String(
            contentsOf: repoRoot.appendingPathComponent("src/main.ferro"),
            encoding: .utf8
        )
        XCTAssertTrue(mainFerro.contains("sentinel_overview"))
        XCTAssertTrue(mainFerro.contains("sentinel_profiles"))
        XCTAssertTrue(mainFerro.contains("sentinel_proposals"))
        XCTAssertTrue(mainFerro.contains("sentinel_activity"))
        XCTAssertTrue(mainFerro.contains("sentinel_enabled: false"))
        XCTAssertTrue(mainFerro.contains("sentinel_mode: \"observe_only\""))
    }
}

private struct StubNoOpenHandlesProbe: SentinelProcessProbe {
    func openHandleHolder(forPath path: String) -> String? { nil }
    func activeBuildProcesses() -> [String] { [] }
    func runningPrograms(named names: Set<String>) -> [String] { [] }
    func hasMountedDiskImage(underPath path: String) -> Bool { false }
}

private struct StubNonGitProbe: SentinelGitSafetyProbe {
    func inspectWorktree(atPath path: String) -> SentinelGitWorktreeState { .notAGitWorktree }
}

private struct StubAcPowerProbe: SentinelPowerProbe {
    func isOnAcPower() -> Bool { true }
    func currentLoadAverage1m() -> Double { 0.5 }
}
