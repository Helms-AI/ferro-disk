import FerroDiskAcp
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelGenUiAndLearningTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-sentinel-pr4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    // MARK: - 1. Generative UI Profile Builder & Key-Path Binding

    func testGenUiBuilderGeneratesValidatedProfileAndConfigUiFromPromptAndRefinesIteratively() async throws {
        let builder = SentinelGenUiProfileBuilder(
            homeDirectory: tempRoot.path,
            aiCompletionPort: nil // deterministic offline template path
        )

        let prompt = "Watch my Shop snapshot folders and alert me if they grow past 10 GB in a day, but never touch any secrets or key files."
        let draft = try await builder.generate(prompt: prompt, baseProfile: nil)

        XCTAssertEqual(draft.providerUsed, "offline-template")
        XCTAssertEqual(draft.profile.schemaVersion, 1)
        XCTAssertEqual(draft.profile.origin, .genUi)
        XCTAssertEqual(draft.profile.category, .snapshots)
        XCTAssertEqual(draft.profile.mode, .observeOnly)
        XCTAssertEqual(draft.profile.triggers.first?.minGrowthMB, 10_240)
        XCTAssertEqual(draft.profile.triggers.first?.windowHours, 24)
        XCTAssertTrue(draft.profile.guards.excludeGlobs.contains { $0.contains("secrets") })
        XCTAssertTrue(draft.profile.guards.excludeGlobs.contains { $0.contains("key") })
        XCTAssertFalse(draft.profile.configUi.isEmpty)

        // Every generated config_ui field must pass strict schema validation & round-trip TOML
        let toml = try SentinelTomlCodec.encode(draft.profile, homeDirectory: tempRoot.path)
        let reparsed = try SentinelTomlCodec.decode(toml, homeDirectory: tempRoot.path)
        XCTAssertEqual(reparsed, draft.profile)

        // Iterative refinement: "also skip anything modified in the last 7 days"
        let refined = try await builder.generate(
            prompt: "also skip anything modified in the last 7 days",
            baseProfile: draft.profile
        )
        XCTAssertEqual(refined.profile.id, draft.profile.id)
        XCTAssertEqual(refined.profile.guards.minAgeHours, 168)
        XCTAssertTrue(refined.changedKeyPaths.contains("guards.min_age_hours"))
    }

    func testASnapshotJobWatchesTheFolderYouNameAndNobodyElsesFolders() async throws {
        let builder = SentinelGenUiProfileBuilder(homeDirectory: tempRoot.path, aiCompletionPort: nil)
        let named = try await builder.generate(prompt: "Watch the snapshots in ~/Backups/shop/** please", baseProfile: nil)
        XCTAssertEqual(named.warnings, [])
        XCTAssertEqual(named.profile.triggers.first?.pathGlob, "~/Backups/shop/**")
        XCTAssertEqual(named.profile.category, .snapshots)
        let general = try await builder.generate(prompt: "Tell me when my snapshots grow", baseProfile: nil)
        XCTAssertEqual(general.profile.name, "Snapshot Watch")
        XCTAssertEqual(general.profile.triggers.first?.pathGlob, "~/Snapshots/**")
        XCTAssertEqual(general.warnings, ["You didn’t name a folder, so this job watches ~/Snapshots. Change it to the folder you mean."])
    }

    func testKeyPathBinderMutatesValidatedFieldsAndRejectsProtectedOrUnknownKeyPaths() throws {
        var profile = SentinelJobProfile(
            id: "binder-test",
            name: "Binder Test",
            category: .caches,
            enabled: true,
            mode: .observeOnly,
            triggers: [
                SentinelTrigger(kind: .indexDelta, pathGlob: "~/Library/Caches/demo-*", minGrowthMB: 512, windowHours: 24),
            ],
            guards: SentinelGuards(minAgeHours: 24, requireGitCleanMerged: false, requireNoOpenHandles: true, requireOnAcPower: false, excludeGlobs: []),
            action: SentinelAction(kind: .notifyOnly),
            budget: .default
        )

        try SentinelProfileKeyPathBinder.applyValue(.int(2048), at: "triggers[0].min_growth_mb", to: &profile, homeDirectory: tempRoot.path)
        XCTAssertEqual(SentinelProfileKeyPathBinder.readValue(keyPath: "triggers[0].min_growth_mb", from: profile), .int(2048))

        try SentinelProfileKeyPathBinder.applyValue(.bool(true), at: "guards.require_on_ac_power", to: &profile, homeDirectory: tempRoot.path)
        XCTAssertTrue(profile.guards.requireOnAcPower)

        // Reject unknown/shell key path
        XCTAssertThrowsError(
            try SentinelProfileKeyPathBinder.applyValue(.string("rm -rf /"), at: "action.shell", to: &profile, homeDirectory: tempRoot.path)
        )

        // Reject protected OS path injection via path_glob
        XCTAssertThrowsError(
            try SentinelProfileKeyPathBinder.applyValue(.string("/System/Library/*"), at: "triggers[0].path_glob", to: &profile, homeDirectory: tempRoot.path)
        )
    }

    // MARK: - 2. Self-Learning Engine & Mandatory Approval Gate

    func testLearningEngineWritesOnlyPendingProposalsAndNeverAutoCreatesProfileToml() async throws {
        let userProfilesDir = tempRoot.appendingPathComponent("profiles", isDirectory: true)
        let proposalsURL = tempRoot.appendingPathComponent("sentinel-proposals.json")
        let suppressedURL = tempRoot.appendingPathComponent("sentinel-suppressed.json")
        let memStore = MachineMemoryStore(
            persistenceURL: tempRoot.appendingPathComponent("machine_memory.json"),
            learnedRulesTomlURL: tempRoot.appendingPathComponent("learned-rules.toml")
        )
        let profileStore = SentinelProfileStore(
            bundledDirectory: nil,
            userDirectory: userProfilesDir,
            pluginDirectory: tempRoot.appendingPathComponent("plugins.d", isDirectory: true),
            configURL: tempRoot.appendingPathComponent("sentinel-config.json"),
            homeDirectory: tempRoot.path
        )

        // Seed 2 recurring growth samples + 2 manual cleanup approvals in MachineMemoryStore
        let t0 = Date().addingTimeInterval(-48 * 3600)
        let t1 = Date().addingTimeInterval(-24 * 3600)
        let growthPath = tempRoot.appendingPathComponent("Library/Caches/runaway-tool").path
        let cleanPath = tempRoot.appendingPathComponent("Library/Caches/repeated-build").path
        try FileManager.default.createDirectory(atPath: growthPath, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: cleanPath, withIntermediateDirectories: true)

        _ = await memStore.recordObservations([(growthPath, "runaway-tool", 1_000_000_000)], now: t0)
        _ = await memStore.recordObservations([(growthPath, "runaway-tool", 4_500_000_000)], now: t1)
        _ = await memStore.recordDecision(path: cleanPath, label: "repeated-build", approved: true, now: t0)
        _ = await memStore.recordDecision(path: cleanPath, label: "repeated-build", approved: true, now: t1)

        // Also feed an inode storm anomaly
        let stormPath = tempRoot.appendingPathComponent("Library/Caches/chrome-clones").path
        try FileManager.default.createDirectory(atPath: stormPath, withIntermediateDirectories: true)
        let stormAnomaly = SentinelVelocityAnomaly(
            path: stormPath,
            label: "chrome-clones",
            deltaBytes: 500_000_000,
            deltaInodes: 42_000,
            bytesPerHour: 500_000_000,
            bytesPerDay: 12_000_000_000,
            inodesPerHour: 42_000,
            windowHours: 1.0,
            severity: "critical",
            summary: "chrome-clones: +42000 inodes"
        )

        let engine = SentinelLearningEngine(
            proposalsURL: proposalsURL,
            suppressedURL: suppressedURL,
            profileStore: profileStore,
            memoryStore: memStore,
            homeDirectory: tempRoot.path
        )

        let generated = await engine.detectAndDraftProposals(
            anomalies: [stormAnomaly],
            uncoveredContributors: []
        )
        XCTAssertEqual(generated.count, 3)

        // NON-NEGOTIABLE INVARIANT: ZERO .toml files written to user profiles directory!
        let existingTomls = (try? FileManager.default.contentsOfDirectory(atPath: userProfilesDir.path)) ?? []
        XCTAssertTrue(existingTomls.isEmpty, "Self-learning MUST NEVER write profile TOMLs without explicit approval")

        // Every proposal must be persisted in sentinel-proposals.json with pending_approval, disabled, observe_only
        let pending = await engine.listProposals(stateFilter: .pendingApproval)
        XCTAssertEqual(pending.count, 3)
        for proposal in pending {
            XCTAssertEqual(proposal.state, .pendingApproval)
            XCTAssertFalse(proposal.draftProfile.enabled, "Draft profile must stay disabled until user approves")
            XCTAssertEqual(proposal.draftProfile.mode, .observeOnly, "Draft profile must default to observe_only")
            XCTAssertFalse(proposal.draftProfile.configUi.isEmpty)
        }

        // Explicit Action 1: Approve & Enable -> writes <id>.toml with origin = learned_approved & Observe & Alert mode
        let first = try XCTUnwrap(pending.first)
        let approvedProfile = try await engine.approveProposal(id: first.id)
        XCTAssertEqual(approvedProfile.origin, .learnedApproved)
        XCTAssertEqual(approvedProfile.mode, .observeOnly)
        XCTAssertTrue(approvedProfile.enabled)
        let savedTomlURL = userProfilesDir.appendingPathComponent("\(approvedProfile.id).toml")
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedTomlURL.path))

        // Explicit Action 3: Dismiss & Mark Keep -> suppresses future proposals & records .keep in MachineMemoryStore
        let second = pending[1]
        try await engine.dismissProposal(id: second.id, markKeepInMemory: true)
        let suppressedPath = try XCTUnwrap(second.evidence.sourcePaths.first)
        let isKept = await memStore.isSuppressedPath(suppressedPath)
        XCTAssertTrue(isKept)

        // Re-running detection MUST NOT re-create approved or dismissed proposals
        let rerun = await engine.detectAndDraftProposals(anomalies: [stormAnomaly], uncoveredContributors: [])
        XCTAssertTrue(rerun.isEmpty)
    }
}
