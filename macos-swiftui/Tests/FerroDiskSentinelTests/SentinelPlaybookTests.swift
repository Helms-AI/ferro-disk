@testable import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelPlaybookTests: XCTestCase {
    private let playbook = SentinelPlaybook.worktrees

    private func item(_ path: String = "/w/a", idle: Double = 30,
                      _ changes: [SentinelPlaybookFlag: Bool?] = [:]) -> SentinelPlaybookItem {
        var flags: [SentinelPlaybookFlag: Bool] = [
            .linkedWorktree: true, .brokenLink: false, .primaryBranch: false, .uncommittedChanges: false,
            .merged: true, .sameChangesInBase: true, .pushed: true, .inUse: false, .locked: false,
            .personalIgnoredFiles: false,
        ]
        for (flag, value) in changes { flags[flag] = value }
        return SentinelPlaybookItem(path: path, flags: flags, measures: [.idleDays: idle, .bytes: 10],
                                    texts: [.repository: "app", .branch: "x"])
    }

    private func item(_ changes: [SentinelPlaybookFlag: Bool?]) -> SentinelPlaybookItem {
        item("/w/a", changes)
    }

    private func group(_ item: SentinelPlaybookItem, _ answers: [String: SentinelPlaybookAnswer] = [:]) -> String? {
        playbook.report(on: [item], answers: answers).groups.first?.id
    }

    // MARK: - Shipped playbook

    func testShippedPlaybookIsValidAndRoundTrips() throws {
        let data = try JSONEncoder().encode(playbook)
        XCTAssertEqual(try SentinelPlaybook.decode(data, homeDirectory: "/Users/someone"), playbook)
    }

    func testWorktreesAreSortedByRiskOfLosingWork() {
        XCTAssertEqual(group(item()), "merged-idle")
        XCTAssertEqual(group(item(idle: 1)), "merged-recent")
        XCTAssertEqual(group(item([.inUse: true])), "in-use")
        XCTAssertEqual(group(item([.uncommittedChanges: true])), "uncommitted")
        XCTAssertEqual(group(item([.personalIgnoredFiles: true])), "ignored-files")
        XCTAssertEqual(group(item([.merged: false])), "same-changes")
        XCTAssertEqual(group(item([.merged: false, .sameChangesInBase: false])), "pushed")
        XCTAssertEqual(group(item([.merged: false, .sameChangesInBase: false, .pushed: false])), "only-here")
        XCTAssertEqual(group(SentinelPlaybookItem(path: "/w/b", flags: [.linkedWorktree: false])), "not-worktrees")
    }

    func testAnswersChangeTheResultAndBadAnswersFallBack() {
        XCTAssertEqual(group(item(idle: 30), ["idle_days": .number(60)]), "merged-recent")
        XCTAssertEqual(group(item(idle: 1), ["idle_days": .number(0)]), "merged-recent")
        XCTAssertEqual(group(item(), ["kept_repositories": .list(["app"])]), "kept")
        XCTAssertEqual(group(item([.merged: false, .sameChangesInBase: false]),
                             ["offer_build_cleanup": .toggle(false)]), "pushed-kept")
    }

    // MARK: - Safety rule

    func testRecklessPlaybookCannotMarkUnsafeWorkForRemoval() {
        let reckless = SentinelPlaybook(
            id: "reckless", name: "Reckless", summary: "Removes everything.", roots: ["~/.worktrees"], questions: [],
            groups: [SentinelPlaybookGroup(id: "all", title: "All", reason: "All", when: .any([
                .flag(.linkedWorktree), .not(.flag(.linkedWorktree)),
            ]), treatment: .removeWorktree)])
        let unsafe: [[SentinelPlaybookFlag: Bool?]] = [
            [.uncommittedChanges: true], [.merged: false], [.inUse: true], [.locked: true], [.primaryBranch: true],
            [.personalIgnoredFiles: true], [.linkedWorktree: false],
            // Unknown is as unsafe as a bad answer.
            [.uncommittedChanges: nil], [.merged: nil], [.inUse: nil], [.locked: nil],
            [.primaryBranch: nil], [.personalIgnoredFiles: nil],
        ]
        for changes in unsafe {
            let report = reckless.report(on: [item(changes)])
            XCTAssertEqual(report.groups.map(\.id), [SentinelPlaybookReport.heldGroupId], "\(changes)")
            XCTAssertNotNil(report.groups.first?.items.first?.heldBecause)
        }
        XCTAssertEqual(reckless.report(on: [item()]).groups.map(\.id), ["all"])
    }

    func testUnknownFactsNeverSatisfyAConditionOrItsOpposite() {
        let blank = SentinelPlaybookItem(path: "/w/c")
        XCTAssertNil(SentinelPlaybookCondition.flag(.merged).evaluate(blank, answers: [:]))
        XCTAssertNil(SentinelPlaybookCondition.not(.flag(.merged)).evaluate(blank, answers: [:]))
        XCTAssertEqual(group(blank), SentinelPlaybookReport.unsortedGroupId)
    }

    func testEveryItemAppearsExactlyOnce() {
        let items = [item("/1"), item("/2", [.inUse: true]), SentinelPlaybookItem(path: "/3")]
        let paths = playbook.report(on: items).groups.flatMap { $0.items.map(\.path) }
        XCTAssertEqual(paths.sorted(), ["/1", "/2", "/3"])
    }

    // MARK: - Format

    func testFormatRejectsAnythingItDoesNotUnderstand() throws {
        func decode(_ edit: (inout [String: Any]) -> Void) throws {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(playbook)) as? [String: Any])
            edit(&object)
            _ = try SentinelPlaybook.decode(JSONSerialization.data(withJSONObject: object), homeDirectory: "/Users/someone")
        }
        XCTAssertNoThrow(try decode { _ in })
        XCTAssertThrowsError(try decode { $0["command"] = "rm -rf ~" })
        XCTAssertThrowsError(try decode { $0["roots"] = ["~"] })
        XCTAssertThrowsError(try decode { $0["roots"] = ["~/x/.."] })
        XCTAssertThrowsError(try decode { $0["roots"] = ["/System/Library"] })
        XCTAssertThrowsError(try decode { $0["roots"] = ["~/.worktrees/**"] })
        XCTAssertThrowsError(try decode { $0["schema_version"] = 2 })
        XCTAssertThrowsError(try decode { $0["questions"] = [Any]() }, "Groups refer to missing questions")
        func group(_ when: [String: Any], _ treatment: String = "keep") -> [[String: Any]] {
            [["id": "g", "title": "T", "reason": "R", "treatment": treatment, "when": when]]
        }
        for when in [["flag": "sudo"], ["flag": "merged", "not": ["flag": "merged"]], ["all": [Any]()]] as [[String: Any]] {
            XCTAssertThrowsError(try decode { $0["questions"] = [Any](); $0["groups"] = group(when) })
        }
        XCTAssertThrowsError(try decode { $0["questions"] = [Any](); $0["groups"] = group(["flag": "merged"], "run_shell") })
        XCTAssertNoThrow(try decode { $0["questions"] = [Any](); $0["groups"] = group(["flag": "merged"]) })
    }

    func testStoreKeepsAnswersAndReportsRejectedFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("playbooks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SentinelPlaybookStore(homeDirectory: home.path)
        try store.save(.number(30), to: "idle_days", in: playbook)
        XCTAssertThrowsError(try store.save(.number(1), to: "idle_days", in: playbook))
        XCTAssertThrowsError(try store.save(.toggle(true), to: "idle_days", in: playbook))
        XCTAssertEqual(store.answers(for: playbook), ["idle_days": .number(30)])
        try Data("{}".utf8).write(to: home.appendingPathComponent(".config/ferrodisk/sentinel/playbooks/bad.json"))
        let loaded = store.load()
        XCTAssertEqual(loaded.playbooks, [playbook])
        XCTAssertEqual(Array(loaded.rejected.keys), ["bad.json"])
    }
}
