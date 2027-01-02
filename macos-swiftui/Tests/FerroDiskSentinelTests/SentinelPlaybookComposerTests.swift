@testable import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelPlaybookComposerTests: XCTestCase {
    private let roots = ["~/.worktrees"]

    /// Merged and idle, merged and large, and unfinished folders.
    private var items: [SentinelPlaybookItem] {
        func item(_ name: String, idle: Double, gigabytes: Double, merged: Bool) -> SentinelPlaybookItem {
            SentinelPlaybookItem(
                path: "/secret-path/\(name)",
                flags: [.linkedWorktree: true, .brokenLink: false, .primaryBranch: false, .uncommittedChanges: false,
                        .merged: merged, .sameChangesInBase: merged, .pushed: merged, .inUse: false, .locked: false,
                        .personalIgnoredFiles: false],
                measures: [.idleDays: idle, .bytes: gigabytes * 1e9],
                texts: [.repository: "secret-repository", .branch: "secret-branch"])
        }
        return [item("a", idle: 10, gigabytes: 0.2, merged: true), item("b", idle: 3, gigabytes: 4, merged: true),
                item("c", idle: 20, gigabytes: 1, merged: false)]
    }

    private func reply(measure: String = "idle_days", removeWhen: String = #"{"flag":"merged"}"#,
                       extra: String = "") -> String {
        """
        {"name":"Left behind","summary":"Cleans finished worktrees.",\(extra)
         "questions":[{"id":"limit","prompt":"How much?","kind":"number","standard":5,"minimum":1,"maximum":30}],
         "groups":[
          {"id":"done","title":"Done","reason":"Finished.","treatment":"remove_worktree",
           "when":{"all":[\(removeWhen),{"measure":"\(measure)","at_least":{"answer":"limit"}}]}},
          {"id":"rest","title":"Rest","reason":"Not finished.","treatment":"remind",
           "when":{"any":[{"flag":"linked_worktree"},{"not":{"flag":"linked_worktree"}}]}}]}
        """
    }

    private func compose(_ model: ScriptedModel) async throws -> SentinelPlaybookDraft {
        try await SentinelPlaybookComposer(model: model, homeDirectory: "/Users/someone")
            .compose(goal: "Clean up", id: "ai-1", roots: roots, items: items)
    }

    func testGoodDraftPassesInOneRoundAndKeepsSentinelsFolders() async throws {
        let model = ScriptedModel([reply(extra: #""roots":["/Users"],"id":"worktrees","#), #"{"mismatches":[]}"#])
        let draft = try await compose(model)
        XCTAssertEqual(draft.rounds, 1)
        XCTAssertEqual(draft.playbook.id, "ai-1")
        XCTAssertEqual(draft.playbook.roots, roots)
        XCTAssertEqual(draft.concerns, [])
    }

    func testModelNeverSeesPathsOrNames() async throws {
        let model = ScriptedModel([reply(), #"{"mismatches":[]}"#])
        _ = try await compose(model)
        let sent = await model.prompts.joined()
        XCTAssertFalse(sent.contains("secret"))
        XCTAssertTrue(sent.contains("merged"))
    }

    func testInvalidReplyIsReturnedWithTheReason() async throws {
        let model = ScriptedModel(["not json", reply(extra: #""command":"rm -rf ~","#), reply(), #"{"mismatches":[]}"#])
        let draft = try await compose(model)
        XCTAssertEqual(draft.rounds, 3)
        let prompts = await model.prompts
        XCTAssertTrue(prompts[1].contains("not a JSON object"))
        XCTAssertTrue(prompts[2].contains("unknown fields"))
    }

    func testQuestionInTheWrongUnitIsRemovedAndReported() async throws {
        // 1 to 30 bytes: every folder is above it, so no answer matters.
        let wrong = reply(measure: "bytes")
        let none = #"{"mismatches":[]}"#
        let fixed = try await compose(ScriptedModel([wrong, none, reply(measure: "gigabytes"), none]))
        XCTAssertEqual(fixed.playbook.questions.map(\.id), ["limit"])
        XCTAssertEqual(fixed.concerns, [])

        let stubborn = try await compose(ScriptedModel([wrong, none, wrong, none]))
        XCTAssertEqual(stubborn.playbook.questions, [])
        XCTAssertTrue(stubborn.concerns.joined().contains("no answer could matter: How much?"))
        XCTAssertNoThrow(try stubborn.playbook.validate())
    }

    func testFixedQuestionsKeepTheirMeaning() {
        let on = SentinelPlaybookCondition.turnedOn("s"), merged = SentinelPlaybookCondition.flag(.merged)
        XCTAssertEqual(SentinelPlaybookCondition.all([merged, on]).fixing(["s": .toggle(true)]), .all([merged]))
        XCTAssertNil(SentinelPlaybookCondition.all([merged, on]).fixing(["s": .toggle(false)]))
        XCTAssertEqual(SentinelPlaybookCondition.any([merged, .not(on)]).fixing(["s": .toggle(true)]), .any([merged]))
        XCTAssertEqual(SentinelPlaybookCondition.atLeast(.idleDays, .answer("n")).fixing(["n": .number(3)]),
                       .atLeast(.idleDays, .literal(3)))
    }

    func testSafetyConditionsAreWrittenIntoRemovalGroups() async throws {
        // The model asks to remove every worktree, finished or not.
        let draft = try await compose(ScriptedModel([
            reply(removeWhen: #"{"flag":"linked_worktree"}"#), #"{"mismatches":[]}"#,
        ]))
        let report = draft.playbook.report(on: items)
        XCTAssertEqual(report.groups.map(\.id), ["done", "rest"])
        XCTAssertEqual(report.groups.last?.items.map(\.path), ["/secret-path/b", "/secret-path/c"])
    }

    func testRequiredConditionsAgreeWithTheSafetyRule() {
        let values: [Bool?] = [true, false, nil]
        for treatment in SentinelPlaybookTreatment.allCases {
            let required = SentinelPlaybookCondition.all(treatment.requiredConditions + [.not(.all([.flag(.brokenLink)]))])
            for flag in SentinelPlaybookFlag.allCases where flag != .brokenLink {
                for value in values {
                    for merged in values {
                        var item = items[0]
                        item.flags[.merged] = merged
                        item.flags[flag] = value
                        XCTAssertEqual(required.evaluate(item, answers: [:]) == true, treatment.blockReason(for: item) == nil,
                                       "\(treatment) \(flag) \(String(describing: value)) merged \(String(describing: merged))")
                    }
                }
            }
        }
    }

    func testQuestionNoFolderNeedsYetIsANoteNotAFailure() throws {
        let playbook = try SentinelPlaybook.decode(Data(reply(measure: "gigabytes", extra: """
            "id":"p","schema_version":1,"roots":["~/.worktrees"],
            """).utf8), homeDirectory: "/Users/someone").withRequiredConditions()
        let replay = SentinelPlaybookReplay(of: playbook, on: [items[0], items[2]])
        XCTAssertEqual(replay.problems, [])
        XCTAssertTrue(replay.notes.joined().contains("No folder is affected"))
    }

    func testStayingSilentAboutTheOnlyCopyIsNoted() throws {
        let quiet = SentinelPlaybook(
            id: "p", name: "P", summary: "S", roots: roots, questions: [],
            groups: [SentinelPlaybookGroup(id: "all", title: "All", reason: "R", when: .flag(.linkedWorktree), treatment: .keep)])
        XCTAssertTrue(SentinelPlaybookReplay(of: quiet, on: items).notes.joined().contains("1 idle folders"))
    }

    func testUnsafeRemovalBehindASwitchIsCaught() throws {
        let playbook = SentinelPlaybook(
            id: "p", name: "P", summary: "S", roots: roots,
            questions: [SentinelPlaybookQuestion(id: "all", prompt: "All?", kind: .toggle, standard: .toggle(false))],
            groups: [
                SentinelPlaybookGroup(id: "x", title: "X", reason: "R", when: .turnedOn("all"), treatment: .removeWorktree),
                SentinelPlaybookGroup(id: "y", title: "Y", reason: "R", when: .flag(.linkedWorktree), treatment: .keep),
            ])
        XCTAssertNil(playbook.report(on: items).groups.first { $0.id == SentinelPlaybookReport.heldGroupId })
        XCTAssertTrue(SentinelPlaybookReplay(of: playbook, on: items).problems.joined().contains("not safe"))
    }

    func testReviewConcernsLeadToOneRevisionAndStayVisible() async throws {
        let model = ScriptedModel([
            reply(), #"{"mismatches":[{"group":"done","problem":"One"},{"group":"rest","problem":"Two"}]}"#,
            reply(), #"{"mismatches":[{"group":"done","problem":"One"},{"group":"invented","problem":"X"}]}"#,
        ])
        let draft = try await compose(model)
        XCTAssertEqual(draft.concerns, ["The AI reviewer doubts \"Done\": One"])
        let prompts = await model.prompts
        XCTAssertTrue(prompts[2].contains(": Two"))
    }

    func testShippedPlaybookPassesItsOwnReplay() {
        var all = items
        all.append(SentinelPlaybookItem(path: "/d", flags: items[2].flags.merging([.pushed: true]) { $1 },
                                        measures: [.idleDays: 9], texts: [.repository: "r"]))
        XCTAssertEqual(SentinelPlaybookReplay(of: .worktrees, on: all).problems, [])
    }

    func testOnlyModelsOnThisMacAreChosen() throws {
        let models = try JSONDecoder().decode(LocalPlaybookModel.Listing.self, from: Data("""
            {"models":[{"name":"big:latest","size":90},{"name":"small:7b","size":10},{"name":"good:27b","size":40},
             {"name":"far:480b","size":30,"remote_host":"https://ollama.com"},{"name":"far:cloud","size":35},
             {"name":"vectors","size":45,"capabilities":["embedding"]}]}
            """.utf8)).models
        XCTAssertEqual(LocalPlaybookModel.choose(from: models, preferred: nil, sizeLimit: 50), "good:27b")
        XCTAssertEqual(LocalPlaybookModel.choose(from: models, preferred: "small:7b", sizeLimit: 50), "small:7b")
        XCTAssertNil(LocalPlaybookModel.choose(from: models, preferred: "far:480b", sizeLimit: 50))
    }

    func testDraftBecomesAPlaybookOnlyWhenAccepted() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SentinelPlaybookStore(homeDirectory: home.path)
        XCTAssertEqual(store.newDraftId(), "ai-worktrees-1")
        let draft = try await compose(ScriptedModel([reply(), #"{"mismatches":[]}"#]))
        try store.save(draft)
        XCTAssertEqual(store.drafts(), [draft])
        XCTAssertEqual(store.load().playbooks.map(\.id), ["worktrees"])
        try store.acceptDraft(id: "ai-1")
        XCTAssertEqual(store.load().playbooks.map(\.id), ["ai-1", "worktrees"])
        XCTAssertEqual(store.drafts(), [])
        XCTAssertThrowsError(try store.acceptDraft(id: "ai-1"))
        XCTAssertThrowsError(try store.discardDraft(id: "../worktrees"))
    }
}

private actor ScriptedModel: PlaybookModel {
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
