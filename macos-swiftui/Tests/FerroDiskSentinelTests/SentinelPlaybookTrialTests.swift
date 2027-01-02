@testable import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelPlaybookTrialTests: XCTestCase {
    private let playbook = SentinelPlaybook.worktrees
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ days: Double) -> Date { start.addingTimeInterval(days * 86_400) }

    private func item(_ path: String, idle: Double = 3, repository: String = "app", branch: String = "x",
                      _ changes: [SentinelPlaybookFlag: Bool] = [:]) -> SentinelPlaybookItem {
        let flags: [SentinelPlaybookFlag: Bool] = [
            .linkedWorktree: true, .brokenLink: false, .primaryBranch: false, .uncommittedChanges: false,
            .merged: true, .sameChangesInBase: true, .pushed: true, .inUse: false, .locked: false,
            .personalIgnoredFiles: false,
        ]
        return SentinelPlaybookItem(path: path, flags: flags.merging(changes) { $1 },
                                    measures: [.idleDays: idle, .bytes: 1e9],
                                    texts: [.repository: repository, .branch: branch])
    }

    private func trial(_ items: [SentinelPlaybookItem]) -> SentinelPlaybookTrial {
        var trial = SentinelPlaybookTrial(startedAt: start)
        trial.note(items, by: playbook, answers: [:], now: start, exists: { _ in true })
        return trial
    }

    private func home() -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("trial-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    // MARK: - What happens to a suggestion

    func testOnlySuggestionsAreFollowed() {
        let trial = trial([item("/a"), item("/b", [.uncommittedChanges: true]), item("/c", idle: 1)])
        XCTAssertEqual(trial.suggestions.map(\.item.path), ["/a"])
        XCTAssertNil(trial.suggestions[0].outcome)
    }

    func testGoingBackToASuggestedFolderCountsAgainstThePlaybook() {
        var trial = trial([item("/a"), item("/b"), item("/quiet")])
        trial.note([item("/a", idle: 1), item("/b", idle: 8, [.uncommittedChanges: true]), item("/quiet", idle: 8)],
                   by: playbook, answers: [:], now: day(5), exists: { _ in true })
        let outcomes = Dictionary(uniqueKeysWithValues: trial.suggestions.map { ($0.item.path, $0.outcome) })
        XCTAssertEqual(outcomes["/a"], .usedAgain)
        XCTAssertEqual(outcomes["/b"], .usedAgain)
        XCTAssertEqual(outcomes["/quiet"], .some(nil))
        // Idle 3 days when suggested, then used 4 days later.
        XCTAssertEqual(trial.suggestions.first { $0.item.path == "/a" }?.item.measures[.idleDays] ?? 0, 7, accuracy: 0.01)
    }

    func testRemovedFolderCountsForThePlaybookUntilItComesBack() {
        var trial = trial([item("/a"), item("/b")])
        trial.note([item("/b", idle: 4)], by: playbook, answers: [:], now: day(1), exists: { $0 != "/a" })
        XCTAssertEqual(trial.suggestions.first { $0.item.path == "/a" }?.outcome, .cleared)
        var reused = trial
        reused.note([item("/a", idle: 0, branch: "other"), item("/b", idle: 5)],
                    by: playbook, answers: [:], now: day(2), exists: { _ in true })
        XCTAssertEqual(reused.suggestions.first { $0.item.path == "/a" }?.outcome, .cleared, "New work at an old path")
        trial.note([item("/a", idle: 0), item("/b", idle: 5)], by: playbook, answers: [:], now: day(2), exists: { _ in true })
        XCTAssertEqual(trial.suggestions.first { $0.item.path == "/a" }?.outcome, .cameBack)
    }

    func testAFailedCheckProvesNothing() {
        var trial = trial([item("/a")])
        trial.note([], by: playbook, answers: [:], now: day(1), exists: { _ in false })
        trial.note([item("/b", idle: 1)], by: playbook, answers: [:], now: day(1), exists: { _ in true })
        XCTAssertEqual(trial.suggestions.map(\.outcome), [nil])
    }

    func testKeptFolderIsNotSuggestedAgainButStillGetsReminders() {
        var trial = trial([item("/a")])
        trial.decide(item("/a"), treatment: .removeWorktree, agreed: false, now: start)
        XCTAssertEqual(trial.keptPaths, ["/a"])
        func groups(_ item: SentinelPlaybookItem) -> [String] {
            playbook.report(on: [item], keeping: trial.keptPaths).groups.map(\.id)
        }
        XCTAssertEqual(groups(item("/a")), [SentinelPlaybookReport.keptByYouGroupId])
        XCTAssertEqual(groups(item("/a", [.uncommittedChanges: true])), ["uncommitted"])
        trial.undoDecision(path: "/a")
        XCTAssertEqual(groups(item("/a")), ["merged-idle"])
    }

    // MARK: - Result

    func testTrialPassesOnlyWithTimeAndEnoughGoodSuggestions() {
        let items = (0..<5).map { item("/\($0)") }
        var trial = trial(items)
        for item in items.prefix(4) { trial.decide(item, treatment: .removeWorktree, agreed: true, now: start) }
        XCTAssertEqual(trial.result(for: playbook, answers: [:], now: day(13.5)).state, .running(daysLeft: 1))
        // The fifth was never touched, which counts once the trial is over.
        let passed = trial.result(for: playbook, answers: [:], now: day(14))
        XCTAssertEqual(passed.state, .passed)
        XCTAssertEqual(passed.good, 5)

        trial.decide(items[0], treatment: .removeWorktree, agreed: false, now: start)
        XCTAssertEqual(trial.result(for: playbook, answers: [:], now: day(14)).state, .needsChange)
        let few = self.trial([item("/only")])
        XCTAssertEqual(few.result(for: playbook, answers: [:], now: day(20)).state, .needsMore)
    }

    func testChangedRulesRestartTheClockAndAreScoredOnPastDecisions() {
        let items = (0..<6).map { item("/\($0)", idle: $0 == 0 ? 3 : 20) }
        var trial = trial(items)
        trial.decide(items[0], treatment: .removeWorktree, agreed: false, now: start)
        let stricter: [String: SentinelPlaybookAnswer] = ["idle_days": .number(10)]
        trial.note(items, by: playbook, answers: stricter, now: day(14), exists: { _ in true })
        XCTAssertEqual(trial.result(for: playbook, answers: stricter, now: day(15)).state, .running(daysLeft: 13))
        XCTAssertEqual(trial.result(for: playbook, answers: stricter, now: day(15)).bad, 0)
        XCTAssertEqual(trial.result(for: playbook, answers: [:], now: day(15)).bad, 1)
        XCTAssertEqual(trial.result(for: playbook, answers: stricter, now: day(28)).state, .passed)
    }

    // MARK: - Lessons

    func testLessonPicksTheAnswerThatSparesMostAndLosesLeast() throws {
        let kept = [item("/k1", idle: 4, repository: "lab"), item("/k2", idle: 30, repository: "lab")]
        let agreed = [item("/g1", idle: 5), item("/g2", idle: 9)]
        var trial = trial(kept + agreed + [item("/open", idle: 9, repository: "lab")])
        for item in kept { trial.decide(item, treatment: .removeWorktree, agreed: false, now: start) }
        for item in agreed { trial.decide(item, treatment: .removeWorktree, agreed: true, now: start) }
        let lesson = try XCTUnwrap(trial.lesson(for: playbook, answers: [:]))
        XCTAssertEqual(lesson.questionId, "kept_repositories")
        XCTAssertEqual(lesson.answer, .list(["lab"]))
        XCTAssertEqual(lesson.spares, 2)
        XCTAssertEqual(lesson.loses, 0)
        XCTAssertEqual(lesson.undecided, 1, "The advice says what else would change")
        XCTAssertNil(trial.lesson(for: playbook, answers: ["kept_repositories": .list(["lab"])]), "Nothing left to learn")
    }

    func testLessonRaisesALimitJustFarEnough() throws {
        let kept = [item("/k1", idle: 4.2, repository: "a"), item("/k2", idle: 5.9, repository: "b")]
        var trial = trial(kept + [item("/g", idle: 20)])
        for item in kept { trial.decide(item, treatment: .removeWorktree, agreed: false, now: start) }
        XCTAssertEqual(trial.lesson(for: playbook, answers: [:])?.answer, .number(6))
    }

    func testOneDecisionIsNotAPattern() {
        var trial = trial([item("/a")])
        trial.decide(item("/a"), treatment: .removeWorktree, agreed: false, now: start)
        XCTAssertNil(trial.lesson(for: playbook, answers: [:]))
    }

    // MARK: - Storage

    func testStoreChecksOnlyDueTrialsAndSharesMeasurements() throws {
        let store = SentinelPlaybookStore(homeDirectory: home().path)
        var checks = 0
        let measure: (SentinelPlaybook) -> [SentinelPlaybookItem] = { _ in checks += 1; return [self.item("/a")] }
        store.checkDueTrials(now: start, measure: measure)
        XCTAssertEqual(checks, 0, "No trial is running")
        try store.startTrial(id: "worktrees", now: start)
        store.checkDueTrials(now: start, measure: measure)
        store.checkDueTrials(now: start.addingTimeInterval(3_600), measure: measure)
        XCTAssertEqual(checks, 1)
        store.checkDueTrials(now: start.addingTimeInterval(7 * 3_600), measure: measure)
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(store.trial(id: "worktrees")?.suggestions.count, 1)
        try store.stopTrial(id: "worktrees")
        store.checkDueTrials(now: day(2), measure: measure)
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(store.trial(id: "worktrees")?.suggestions.count, 1, "Stopping keeps what was learned")
        XCTAssertThrowsError(try store.startTrial(id: "../x", now: start))
    }

    func testSimultaneousChangesAreAllKept() throws {
        let store = SentinelPlaybookStore(homeDirectory: home().path)
        try store.startTrial(id: "worktrees", now: start)
        let items = (0..<20).map { item("/\($0)") }
        DispatchQueue.concurrentPerform(iterations: 20) { index in
            _ = try? store.updateTrial(id: "worktrees") {
                $0.decide(items[index], treatment: .removeWorktree, agreed: true)
            }
        }
        XCTAssertEqual(store.trial(id: "worktrees")?.suggestions.count, 20)
    }

    // MARK: - New drafts learn from past decisions

    func testAIDraftIsToldAboutAndTestedOnPastDecisions() async throws {
        let past = trial([item("/secret/a", repository: "secret"), item("/secret/b", repository: "secret")])
        var decided = past
        for path in ["/secret/a", "/secret/b"] {
            decided.decide(item(path, repository: "secret"), treatment: .removeWorktree, agreed: false, now: start)
        }
        let reply = """
            {"name":"N","summary":"S","questions":[],"groups":[
             {"id":"done","title":"Done","reason":"R","treatment":"remove_worktree","when":{"flag":"merged"}},
             {"id":"rest","title":"Rest","reason":"R","treatment":"remind","when":{"any":[{"flag":"linked_worktree"},{"not":{"flag":"linked_worktree"}}]}}]}
            """
        let model = RecordingModel([reply, #"{"mismatches":[]}"#, reply, #"{"mismatches":[]}"#])
        let draft = try await SentinelPlaybookComposer(model: model, homeDirectory: "/Users/someone").compose(
            goal: "Clean", id: "ai-1", roots: ["~/.worktrees"], items: [item("/w")], decisions: decided.suggestions)
        XCTAssertTrue(draft.concerns.joined().contains("2 folders"), "\(draft.concerns)")
        let prompts = await model.prompts
        XCTAssertTrue(prompts[0].contains("kept"))
        XCTAssertFalse(prompts.joined().contains("secret"))
    }
}

private actor RecordingModel: PlaybookModel {
    nonisolated let name = "scripted"
    private var replies: [String]
    private(set) var prompts: [String] = []
    init(_ replies: [String]) { self.replies = replies }
    func reply(system: String, user: String, schema: Data) async throws -> String {
        prompts.append(user)
        guard !replies.isEmpty else { throw PlaybookModelError.failed("no reply left") }
        return replies.removeFirst()
    }
}
