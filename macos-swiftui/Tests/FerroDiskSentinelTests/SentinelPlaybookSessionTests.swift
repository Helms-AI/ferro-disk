@testable import FerroDiskSentinel
import Foundation
import XCTest

@MainActor
final class SentinelPlaybookSessionTests: XCTestCase {
    private var home: URL!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("session-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: home)
    }

    private nonisolated static let merged = SentinelPlaybookItem(
        path: "/w/a",
        flags: [.linkedWorktree: true, .brokenLink: false, .primaryBranch: false, .uncommittedChanges: false,
                .merged: true, .sameChangesInBase: true, .pushed: true, .inUse: false, .locked: false,
                .personalIgnoredFiles: false],
        measures: [.idleDays: 10, .bytes: 5], texts: [.repository: "app"])

    private func session(replies: [String] = [], counter: Counter = Counter()) -> SentinelPlaybookSession {
        SentinelPlaybookSession(
            store: SentinelPlaybookStore(homeDirectory: home.path),
            measure: { _ in await counter.add(); return [Self.merged] },
            findModel: { Replies(replies) })
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testAnswersSortAgainWithoutMeasuringAgain() async throws {
        let counter = Counter()
        let session = session(counter: counter)
        XCTAssertNil(session.report)
        session.measureIfNeeded()
        try await wait { session.report != nil }
        XCTAssertEqual(session.report?.groups.map(\.id), ["merged-idle"])

        let idle = try XCTUnwrap(session.selected.questions.first { $0.id == "idle_days" })
        session.setAnswer(.number(30), to: idle)
        XCTAssertEqual(session.report?.groups.map(\.id), ["merged-recent"])
        session.setAnswer(.number(0), to: idle)
        XCTAssertNotNil(session.errorMessage)
        XCTAssertEqual(session.answer(to: idle), .number(30))
        session.measureIfNeeded()
        let measured = await counter.value
        XCTAssertEqual(measured, 1)
        XCTAssertEqual(self.session().answer(to: idle), .number(30), "Answers survive a restart")
    }

    func testDraftIsWrittenSelectedAndAccepted() async throws {
        let session = session(replies: [
            """
            {"name":"Mine","summary":"S","questions":[],"groups":[{"id":"all","title":"All","reason":"R",
             "treatment":"remind","when":{"flag":"linked_worktree"}}]}
            """, #"{"mismatches":[]}"#,
        ])
        session.write(goal: "Remind me")
        XCTAssertTrue(session.isWriting)
        try await wait { !session.isWriting }
        XCTAssertNil(session.errorMessage)
        XCTAssertEqual(session.draft?.playbook.name, "Mine")
        XCTAssertEqual(session.report?.groups.map(\.id), ["all"])
        session.acceptDraft()
        XCTAssertNil(session.draft)
        XCTAssertEqual(session.selected.name, "Mine")
        XCTAssertEqual(session.trial?.isRunning, true, "An accepted draft starts on trial")
    }

    func testDecisionsInATrialChangeTheReportAndSurviveARestart() async throws {
        let session = session()
        session.measureIfNeeded()
        try await wait { session.report != nil }
        session.decide(path: "/w/a", agreed: false)
        XCTAssertNil(session.trial, "Decisions need a trial")
        session.startTrial()
        XCTAssertEqual(session.trial?.suggestions.map(\.item.path), ["/w/a"], "The current folders count at once")
        session.decide(path: "/w/a", agreed: false)
        XCTAssertEqual(session.report?.groups.map(\.id), [SentinelPlaybookReport.keptByYouGroupId])
        XCTAssertEqual(session.trialResult?.bad, 1)
        XCTAssertEqual(self.session().trial?.keptPaths, ["/w/a"])
        session.undoDecision(path: "/w/a")
        XCTAssertEqual(session.report?.groups.map(\.id), ["merged-idle"])
        session.stopTrial()
        XCTAssertEqual(session.trial?.isRunning, false)
    }

    func testFailedOrCancelledWritingLeavesNoDraft() async throws {
        let failing = session()
        failing.write(goal: "Anything")
        try await wait { !failing.isWriting }
        XCTAssertNotNil(failing.errorMessage)
        failing.write(goal: "Anything")
        failing.cancelWriting()
        XCTAssertFalse(failing.isWriting)
        XCTAssertEqual(failing.drafts, [])
    }
}

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

private actor Replies: PlaybookModel {
    nonisolated let name = "scripted"
    private var replies: [String]
    init(_ replies: [String]) { self.replies = replies }
    func reply(system: String, user: String, schema: Data) async throws -> String {
        guard !replies.isEmpty else { throw PlaybookModelError.failed("no reply left") }
        return replies.removeFirst()
    }
}
