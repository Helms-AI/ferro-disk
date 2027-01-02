import FerroDiskAcp
import FerroDiskScanner
@testable import FerroDiskSentinel
import Foundation
import XCTest

final class WorktreeJanitorTests: XCTestCase {
    private var home: URL!
    private var repo: URL!
    private var worktrees: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.standardizedFileURL
            .appendingPathComponent("janitor-\(UUID().uuidString)", isDirectory: true)
        repo = home.appendingPathComponent("src/app", isDirectory: true)
        worktrees = home.appendingPathComponent(".worktrees/app", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktrees, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"])
        try Data(".env\nnode_modules/\n.build/\n".utf8).write(to: repo.appendingPathComponent(".gitignore"))
        try git(["add", "."])
        try commit("base")
    }

    override func tearDownWithError() throws {
        if let home { try? FileManager.default.removeItem(at: home) }
    }

    // MARK: - Git safety

    func testMergedWorktreeIsSafeAndUnmergedWorkIsNot() throws {
        let merged = try addWorktree("merged")
        let unmerged = try addWorktree("unmerged")
        try Data("work".utf8).write(to: unmerged.appendingPathComponent("a.txt"))
        try git(["add", "."], in: unmerged)
        try commit("work", in: unmerged)

        XCTAssertEqual(LiveGitSafetyProbe().inspectWorktree(atPath: merged.path), .cleanMergedSecondary)
        guard case .unmerged = LiveGitSafetyProbe().inspectWorktree(atPath: unmerged.path) else {
            return XCTFail("Commits outside the base branch must block removal")
        }
    }

    func testIgnoredFilesBlockRemovalUnlessTheyAreBuildOutput() throws {
        let tree = try addWorktree("ignored")
        let modules = tree.appendingPathComponent("node_modules/pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: modules.appendingPathComponent("index.js"))
        XCTAssertEqual(LiveGitSafetyProbe().inspectWorktree(atPath: tree.path), .cleanMergedSecondary)

        try Data("SECRET=1".utf8).write(to: tree.appendingPathComponent(".env"))
        guard case .ignoredFiles(let detail) = LiveGitSafetyProbe().inspectWorktree(atPath: tree.path) else {
            return XCTFail("git status hides ignored files, but removal would delete them")
        }
        XCTAssertTrue(detail.contains(".env"))
    }

    func testLockedWorktreeIsBlocked() throws {
        let tree = try addWorktree("locked")
        try git(["worktree", "lock", tree.path])
        guard case .locked = LiveGitSafetyProbe().inspectWorktree(atPath: tree.path) else {
            return XCTFail("A locked worktree must be left alone")
        }
    }

    func testInspectionDoesNotRefreshTheGitIndex() throws {
        let tree = try addWorktree("untouched")
        let index = repo.appendingPathComponent(".git/worktrees/untouched/index")
        // A stat mismatch makes an ordinary `git status` rewrite the index.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-9_000)],
                                              ofItemAtPath: tree.appendingPathComponent(".gitignore").path)
        let before = try Data(contentsOf: index)
        _ = LiveGitSafetyProbe().inspectWorktree(atPath: tree.path)
        XCTAssertEqual(try Data(contentsOf: index), before)
    }

    // MARK: - Process safety

    func testProcessProbeSeesEveryProcess() {
        let pids = DarwinProcessProbe.liveProcessIds()
        // launchd is the oldest process, so a truncated list loses it first.
        XCTAssertTrue(pids.contains(1))
        XCTAssertTrue(pids.contains(getpid()))
    }

    func testWorkingDirectoryCountsAsInUse() throws {
        let tree = try addWorktree("occupied")
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        sleeper.currentDirectoryURL = tree
        try sleeper.run()
        defer { sleeper.terminate(); sleeper.waitUntilExit() }
        XCTAssertNotNil(DarwinProcessProbe().openHandleHolder(forPath: tree.path))
    }

    func testSnapshotMatchesWholeFoldersOnly() {
        let snapshot = SentinelOpenPathSnapshot(holders: [
            "/w/app-two/file": "editor(pid=7)", "/w/app/src/a": "shell(pid=8)",
        ])
        XCTAssertEqual(snapshot.holder(forPath: "/w/app"), "shell(pid=8)")
        XCTAssertEqual(snapshot.holder(forPath: "/w/app/src/a"), "shell(pid=8)")
        XCTAssertNil(snapshot.holder(forPath: "/w/ap"))
        XCTAssertNil(snapshot.holder(forPath: "/w/app/other"))
    }

    // MARK: - Discovery

    func testSweepFindsAbandonedWorktreesAndNothingInsideThem() throws {
        let first = try addWorktree("first")
        let nested = worktrees.appendingPathComponent("group/second")
        try git(["worktree", "add", "-q", "-b", "second", nested.path])
        let inner = first.appendingPathComponent("vendor/lib", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: worktrees.appendingPathComponent("plain"), withIntermediateDirectories: true)

        let found = LinkedWorktreeDiscovery(homeDirectory: home.path).worktreeRoots(for: janitor())
        XCTAssertEqual(Set(found), [first.path, nested.path])
    }

    func testIdleTimeComesFromGitActivity() throws {
        let tree = try addWorktree("idle")
        let old = Date().addingTimeInterval(-10 * 86_400)
        let metadata = repo.appendingPathComponent(".git/worktrees/idle")
        for url in [tree, metadata.appendingPathComponent("HEAD"), metadata.appendingPathComponent("logs/HEAD")] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        let activity = try XCTUnwrap(LinkedWorktreeDiscovery.lastActivity(atPath: tree.path))
        XCTAssertEqual(activity.timeIntervalSince(old), 0, accuracy: 2)
    }

    // MARK: - Pipeline

    func testUnrelatedBuildDoesNotBlockAWorktreeAndInnerFilesAreIgnored() async throws {
        let tree = try addWorktree("idle-merged")
        let inner = tree.appendingPathComponent(".gitignore").path
        let outcome = await pipeline(builds: ["swift-frontend"]).evaluate(
            candidates: [candidate(inner), candidate(tree.path)],
            profiles: [janitor()], globalMode: .observeOnly, dryRun: false)
        XCTAssertEqual(outcome.matched.map(\.path), [tree.path])
        XCTAssertTrue(outcome.deadLetters.isEmpty)
    }

    func testRemovalNeedsGuardedReclaimAndKeepsTheBranch() async throws {
        let tree = try addWorktree("remove-me")
        let auto = await pipeline().evaluate(
            candidates: [candidate(tree.path)], profiles: [janitor()], globalMode: .autoTrash, dryRun: false)
        XCTAssertEqual(auto.matched.first?.executed, false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tree.path))

        let guarded = await pipeline().evaluate(
            candidates: [candidate(tree.path)], profiles: [janitor()], globalMode: .guardedReclaim, dryRun: false)
        XCTAssertEqual(guarded.matched.first?.executed, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tree.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git/worktrees/remove-me").path))
        XCTAssertEqual(try git(["branch", "--list", "remove-me"]).trimmingCharacters(in: .whitespacesAndNewlines), "remove-me")
    }

    func testRemovalRefusesWorkThatAppearsAfterInspection() throws {
        let tree = try addWorktree("late-change")
        try Data("new".utf8).write(to: tree.appendingPathComponent("late.txt"))
        XCTAssertThrowsError(try LiveSentinelExecutor().removeLinkedWorktree(atPath: tree.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tree.path))
    }

    // MARK: - Proposals

    func testFolderCoveredByAProfileIsNotProposedAgain() async throws {
        let store = SentinelProfileStore(homeDirectory: home.path)
        _ = try store.saveUserProfile(janitor())
        let engine = SentinelLearningEngine(
            proposalsURL: home.appendingPathComponent("proposals.json"),
            suppressedURL: home.appendingPathComponent("suppressed.json"),
            profileStore: store, memoryStore: memory(), homeDirectory: home.path)
        let drafted = await engine.detectAndDraftProposals(uncoveredContributors: [
            SentinelUncoveredContributor(path: home.appendingPathComponent(".worktrees").path,
                                         label: ".worktrees", bytes: 2_000_000_000),
        ])
        XCTAssertTrue(drafted.isEmpty)
    }

    // MARK: - Playbook facts

    func testCollectorMeasuresFactsFromRealWorktrees() throws {
        let merged = try addWorktree("merged")
        let local = try addWorktree("local")
        try Data("work".utf8).write(to: local.appendingPathComponent("a.txt"))
        try git(["add", "."], in: local)
        try commit("work", in: local)
        let broken = try addWorktree("broken")
        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git/worktrees/broken"))
        let plain = worktrees.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        // The same change, committed separately on a base branch that was pushed.
        let picked = try addWorktree("picked")
        try Data("fix".utf8).write(to: picked.appendingPathComponent("fix.txt"))
        try git(["add", "."], in: picked)
        try commit("fix", in: picked)
        try commit("unrelated", in: repo, allowEmpty: true)
        try Data("fix".utf8).write(to: repo.appendingPathComponent("fix.txt"))
        try git(["add", "."])
        try commit("fix, squashed")
        try git(["update-ref", "refs/remotes/origin/main", "main"])

        let items = WorktreeFactCollector(homeDirectory: home.path).collect(roots: ["~/.worktrees"]) { _ in nil }
        let facts = Dictionary(uniqueKeysWithValues: items.map { ($0.path, $0) })
        XCTAssertEqual(facts.count, 5)
        XCTAssertEqual(facts[merged.path]?.flags[.merged], true)
        XCTAssertEqual(facts[merged.path]?.texts[.repository], "app")
        XCTAssertNil(facts[merged.path]?.measures[.bytes], "An unmeasured size is unknown, not zero")
        XCTAssertEqual(facts[local.path]?.flags[.merged], false)
        XCTAssertEqual(facts[local.path]?.flags[.pushed], false)
        XCTAssertEqual(facts[local.path]?.flags[.sameChangesInBase], false)
        XCTAssertEqual(facts[picked.path]?.flags[.merged], false)
        XCTAssertEqual(facts[picked.path]?.flags[.sameChangesInBase], true)
        XCTAssertEqual(facts[broken.path]?.flags[.brokenLink], true)
        XCTAssertEqual(facts[plain.path]?.flags[.linkedWorktree], false)
    }

    // MARK: - Helpers

    private func janitor() -> SentinelJobProfile {
        SentinelJobProfile(
            id: "test-janitor", name: "Test Janitor", category: .worktrees, mode: .guardedReclaim,
            triggers: [SentinelTrigger(kind: .pathWatch, pathGlob: "~/.worktrees/**")],
            guards: SentinelGuards(minAgeHours: 0, requireGitCleanMerged: true),
            action: SentinelAction(kind: .pruneGitWorktrees),
            budget: SentinelBudget(cooldownMinutes: 0))
    }

    private func candidate(_ path: String) -> SentinelCandidate {
        SentinelCandidate(path: path, bytes: 1_000, modifiedAt: Date().addingTimeInterval(-500_000))
    }

    private func memory() -> MachineMemoryStore {
        MachineMemoryStore(persistenceURL: home.appendingPathComponent("memory.json"),
                           learnedRulesTomlURL: home.appendingPathComponent("rules.toml"))
    }

    private func pipeline(builds: [String] = []) -> SentinelGuardedPipeline {
        SentinelGuardedPipeline(
            homeDirectory: home.path, memoryStore: memory(), processProbe: BuildOnlyProbe(builds: builds),
            historyFileURL: home.appendingPathComponent("history.json"),
            eventsLogURL: home.appendingPathComponent("events.jsonl"))
    }

    private func addWorktree(_ name: String) throws -> URL {
        let url = worktrees.appendingPathComponent(name)
        try git(["worktree", "add", "-q", "-b", name, url.path])
        return url
    }

    private func commit(_ message: String, in directory: URL? = nil, allowEmpty: Bool = false) throws {
        try git(["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false",
                 "commit", "-q", "-m", message] + (allowEmpty ? ["--allow-empty"] : []), in: directory)
    }

    @discardableResult
    private func git(_ arguments: [String], in directory: URL? = nil) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", (directory ?? repo).path] + arguments
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "git", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: arguments.joined(separator: " ")])
        }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct BuildOnlyProbe: SentinelProcessProbe {
    let builds: [String]
    func openHandleHolder(forPath path: String) -> String? { nil }
    func activeBuildProcesses() -> [String] { builds }
    func runningPrograms(named names: Set<String>) -> [String] { [] }
    func hasMountedDiskImage(underPath path: String) -> Bool { false }
}
