import FerroDiskSentinel
import XCTest
@testable import FerroDisk

final class JobPresentationTests: XCTestCase {
    private func job(
        _ action: SentinelActionKind = .trashPaths, adapter: SentinelToolAdapter? = nil, mode: SentinelOperatingMode = .inherit,
        triggers: [SentinelTrigger] = [], guards: SentinelGuards = .default, budget: SentinelBudget = .default
    ) -> SentinelJobProfile {
        SentinelJobProfile(
            id: "job", name: "Job", category: .caches, mode: mode, triggers: triggers, guards: guards,
            action: SentinelAction(kind: action, adapter: adapter), budget: budget)
    }

    private func shown(_ job: SentinelJobProfile, global: SentinelGlobalMode = .guardedReclaim, on: Bool = true) -> JobPresentation {
        JobPresentation(job, globalMode: global, isSentinelOn: on, bytes: { "\($0 / 1_048_576) MB" })
    }

    func testAJobSaysWhatItWatchesInSentences() {
        let job = job(triggers: [
            SentinelTrigger(kind: .pathWatch, pathGlob: "~/.npm/**", minGrowthMB: 512, windowHours: 24),
            SentinelTrigger(kind: .indexDelta, minGrowthMB: 5120, minInodeDelta: 50_000, windowHours: 1),
            SentinelTrigger(kind: .pathWatch, pathGlob: "~/Models", aboveSizeMB: 2048),
            SentinelTrigger(kind: .pathWatch, pathGlob: "~/Any"),
            SentinelTrigger(kind: .headroom, headroomBelowPercent: 15),
            SentinelTrigger(kind: .schedule, intervalMinutes: 180),
        ])
        XCTAssertEqual(shown(job).watches, [
            .init(path: "~/.npm/**", when: "Grows by 512 MB within a day"),
            .init(path: nil, when: "Any folder grows by 5120 MB, or gains 50,000 files, within an hour"),
            .init(path: "~/Models", when: "Is larger than 2048 MB"),
            .init(path: "~/Any", when: "Grows at all"),
            .init(path: nil, when: "Free space falls below 15%"),
            .init(path: nil, when: "Every 3 hours"),
        ])
    }

    func testAJobSaysWhatItDoesInTheModeThatCounts() {
        XCTAssertEqual(shown(job(.notifyOnly)).does, "It only tells you, and never changes a file.")
        XCTAssertEqual(shown(job(.trashPaths)).does, "It moves what it finds to the Trash.")
        XCTAssertEqual(shown(job(.directUnlinkCache)).does, "It deletes what it finds for good.")
        XCTAssertEqual(shown(job(.directUnlinkCache), global: .autoTrash).does, "It moves what it finds to the Trash.")
        XCTAssertEqual(shown(job(.pruneGitWorktrees)).does, "It removes the worktree for good and keeps its branch.")
        XCTAssertEqual(shown(job(.toolAdapter, adapter: .dockerBuilderPrune)).does,
                       "It runs Docker’s own cleaner, which deletes for good.")
        XCTAssertEqual(shown(job(.toolAdapter, adapter: .dockerBuilderPrune), global: .autoTrash).does,
                       "It only tells you. Docker’s own cleaner deletes for good, so it needs Guarded Reclaim.")
        XCTAssertEqual(shown(job(.pruneGitWorktrees), global: .autoTrash).does,
                       "It only tells you. Removing a worktree can’t be undone, so it needs Guarded Reclaim.")
        XCTAssertEqual(shown(job(.trashPaths), global: .observeOnly).does,
                       "It only tells you, because Sentinel is set to Observe & Alert.")
        XCTAssertEqual(shown(job(.trashPaths, mode: .observeOnly)).does,
                       "It only tells you, because this job is set to Observe & Alert.")
    }

    func testTheRowNamesTheStrongestThingAJobMayDo() {
        XCTAssertEqual(shown(job(.notifyOnly)).power, .tells)
        XCTAssertEqual(shown(job(.trashPaths)).power, .trashes)
        XCTAssertEqual(shown(job(.toolAdapter, adapter: .brewCleanup)).power, .deletes)
        XCTAssertEqual(shown(job(.toolAdapter, adapter: .brewCleanup), global: .autoTrash).power, .tells)
    }

    func testAJobSaysWhatMustBeTrueBeforeItTouchesAFile() {
        let careful = job(guards: SentinelGuards(
            minAgeHours: 72, requireGitCleanMerged: true, requireNoOpenHandles: true, requireOnAcPower: true, excludeGlobs: ["~/Keep/**"]))
        XCTAssertEqual(shown(careful).conditions, [
            "Nothing in it changed for 3 days", "Its Git work is committed and merged", "No program has it open",
            "The Mac is plugged in", "It isn’t in ~/Keep/**",
        ])
        XCTAssertEqual(shown(careful).limit, "At most 20480 MB and 50,000 files each time, then a pause of 6 hours.")
        XCTAssertEqual(shown(job(.notifyOnly)).conditions, [], "a job that only tells has nothing to protect")
        XCTAssertEqual(shown(job(.notifyOnly)).limit, "The same message comes again after 6 hours at the earliest.")
        XCTAssertEqual(
            shown(job(.notifyOnly, budget: SentinelBudget(cooldownMinutes: 1))).limit,
            "The same message comes again after 15 minutes at the earliest.")
    }

    func testAJobSaysWhenItIsNotRunning() {
        var off = job()
        off.enabled = false
        XCTAssertEqual(shown(off).paused, "This job is off.")
        XCTAssertEqual(shown(job(), on: false).paused, "Sentinel is off, so this job isn’t running.")
        XCTAssertNil(shown(job()).paused)
    }

    func testActivityNamesTheJobAndOffersTheTrashOnlyForWhatIsThere() {
        func shown(_ kind: String, _ detail: String, _ id: String = "job") -> SentinelEventPresentation {
            SentinelEventPresentation(
                SentinelEventRecord(timestamp: Date(), kind: kind, profileId: id, path: "/a", bytes: 1, stage: nil, detail: detail), jobs: [job()])
        }
        let trashed = shown("action", "Moved to Trash")
        XCTAssertEqual(trashed.label, "Done")
        XCTAssertEqual(trashed.source, "Job")
        XCTAssertTrue(trashed.isInTrash)
        XCTAssertFalse(shown("action", "Deleted for good").isInTrash)
        XCTAssertEqual(shown("dead_letter", "In use").label, "Left alone")
        XCTAssertEqual(shown("dry_run", "").label, "Tried")
        XCTAssertEqual(shown("observe", "").label, "Told you")
        XCTAssertEqual(shown("lifecycle", "", "sentinel").source, "Sentinel")
        XCTAssertEqual(shown("action", "", "old-job").source, "old-job", "a job that is gone keeps its file name")
    }

    func testTheSentinelScreenUsesWordsPeopleKnow() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/FerroDisk")
        for file in ["ScreensSentinel.swift", "JobsView.swift", "SentinelModelExtension.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for word in ["fail-closed", "Gen UI", "Generative", "Self-Learning", "inode storm", "Dry-Run", "Zero Disk Mutations",
                         "Two-Way Sync", "bound fields", "schema_version", "Heavyweight", "sentinel-proposals.json"] {
                XCTAssertFalse(text.contains(word), "\(file) says \(word)")
            }
        }
    }
}
