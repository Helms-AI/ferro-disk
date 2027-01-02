import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelInvestigatorTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("ferro-investigate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    // MARK: Choosing a model

    func testNothingIsChosenUntilTheUserChooses() throws {
        let store = SentinelModelChoiceStore(homeDirectory: home.path)
        XCTAssertThrowsError(try store.load()) { XCTAssertEqual($0 as? SentinelModelChoiceError, .notChosen) }
        let choice = try SentinelModelChoice(provider: .claude, model: "haiku")
        try store.save(choice)
        XCTAssertEqual(try store.load(), choice)
    }

    func testAModelNameCannotBeAnOption() throws {
        for name in ["", "--dangerously-skip-permissions", "a b", "x\ny", String(repeating: "a", count: 101)] {
            XCTAssertThrowsError(try SentinelModelChoice(provider: .claude, model: name), name)
        }
        XCTAssertNoThrow(try SentinelModelChoice(provider: .ollama, model: "qwen3.8:27b-mlx"))
        let file = home.appendingPathComponent(".config/ferrodisk/sentinel/model.json")
        try write(file, #"{"provider":"claude","model":"--tools"}"#)
        XCTAssertThrowsError(try SentinelModelChoiceStore(homeDirectory: home.path).load())
    }

    // MARK: Cloud commands

    func testClaudeRunsWithoutToolsInAnEmptyFolder() async throws {
        let text = try await reply(.claude, script: #"printf '{"is_error":false,"structured_output":{"ok":true}}'"#)
        XCTAssertEqual(text, #"{"ok":true}"#)
        let seen = try recorded()
        XCTAssertEqual(seen.input, "the facts")
        XCTAssertEqual(seen.files, "")
        XCTAssertEqual(seen.value(after: "--tools"), "")
        XCTAssertEqual(seen.value(after: "--setting-sources"), "")
        XCTAssertEqual(seen.value(after: "--model"), "small")
        for option in ["--strict-mcp-config", "--no-session-persistence", "--safe-mode"] {
            XCTAssertTrue(seen.arguments.contains(option), option)
        }
    }

    func testCodexRunsWithItsToolsOff() async throws {
        let text = try await reply(.codex, script: #"""
            echo '{"type":"thread.started"}'
            echo '{"type":"item.completed","item":{"type":"reasoning","text":"hm"}}'
            echo '{"type":"item.completed","item":{"type":"agent_message","text":"{\"ok\":true}"}}'
            """#)
        XCTAssertEqual(text, #"{"ok":true}"#)
        let seen = try recorded()
        let disabled = zip(seen.arguments, seen.arguments.dropFirst()).filter { $0.0 == "--disable" }.map(\.1)
        for feature in ["shell_tool", "unified_exec", "code_mode_host", "apps", "plugins", "hooks", "view_image"] {
            XCTAssertTrue(disabled.contains(feature), feature)
        }
        for option in ["--strict-config", "--ignore-user-config", "--ephemeral"] {
            XCTAssertTrue(seen.arguments.contains(option), option)
        }
        XCTAssertEqual(seen.value(after: "--sandbox"), "read-only")
    }

    func testAnAnswerThatUsedAToolIsRefused() async throws {
        await assertFails(.codex, script: #"""
            echo '{"type":"item.completed","item":{"type":"command_execution","command":"cat x"}}'
            echo '{"type":"item.completed","item":{"type":"agent_message","text":"{}"}}'
            """#, mentions: "tool")
    }

    func testFailuresSayWhatWentWrong() async throws {
        await assertFails(.codex, script: #"""
            echo '{"type":"turn.failed","error":{"message":"You hit your usage limit."}}'; exit 1
            """#, mentions: "usage limit")
        await assertFails(.claude, script: #"printf '{"is_error":true,"result":"Please log in"}'; exit 1"#, mentions: "log in")
        await assertFails(.claude, script: "sleep 30", timeout: 1, mentions: "too long")
    }

    // MARK: Finding folders

    func testFinderReportsTheFolderThatHoldsTheSpace() throws {
        try write(home.appendingPathComponent("code/app/Package.swift"), "")
        try write(home.appendingPathComponent("code/app/out/CACHEDIR.TAG"), "Signature: 8a477f597d28d172789f06886806bc55")
        let found = find([
            "": ["code": 60, "models": 50, "Documents": 30, "small": 1],
            "code": ["app": 60],
            "code/app": ["out": 40, "src": 2, "data": 18],
            "code/app/out": ["debug": 40],
            "code/app/data": ["a": 9, "b": 9],
            "Documents": ["Client": 30],
        ], covered: ["models"])
        XCTAssertEqual(found.map { relative($0.path) }, ["code/app/out", "Documents", "code/app/data"])
        XCTAssertEqual(found.map { $0.bytes / gigabyte }, [40, 30, 18])
        XCTAssertEqual(found[0].evidence, [.cacheTag])
        XCTAssertEqual(found[1].evidence, [.personal])
        XCTAssertEqual(found[1].contents, [], "Names in personal folders are never collected")
        XCTAssertEqual(found[2].contents.map(\.name), ["a", "b"])
    }

    func testFinderReportsOnlyTheUnexplainedPartOfAFolder() {
        let found = find([
            "": ["stuff": 62], "stuff": ["big": 30, "known": 20, "x": 6, "y": 6], "stuff/big": ["z": 9],
        ], covered: ["stuff/known"])
        XCTAssertEqual(found.map { relative($0.path) }, ["stuff/big", "stuff"])
        XCTAssertEqual(found[1].bytes / gigabyte, 12)
        XCTAssertEqual(found[1].evidence, [.partial])
        XCTAssertEqual(found[1].contents.map(\.name), ["x", "y"])
    }

    func testFinderRecognizesIgnoredBuildOutputAndRepositories() throws {
        let app = home.appendingPathComponent("app")
        try write(app.appendingPathComponent("package.json"), "{}")
        try write(app.appendingPathComponent(".gitignore"), "dist/\nsecrets/\n")
        try write(app.appendingPathComponent("dist/a"), "")
        try write(app.appendingPathComponent("media/a"), "")
        try write(home.appendingPathComponent("old/project/.git/HEAD"), "")
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["init", "-q", app.path]
        try git.run()
        git.waitUntilExit()
        let found = find([
            "": ["app": 50, "old": 15], "app": ["dist": 30, "media": 20], "app/dist": [:], "app/media": [:], "old": ["project": 9],
        ], covered: [])
        XCTAssertEqual(found.map { relative($0.path) }, ["app/dist", "app/media", "old"])
        XCTAssertEqual(found.map(\.evidence), [[.buildOutput], [.trackedProject], [.repository]])
    }

    // MARK: Checking answers

    func testTheModelSeesFactsButNotTheHomeFolder() async throws {
        let model = FixedModel(#"{"answers":[]}"#)
        let folder = SentinelUnknownFolder(
            path: home.path + "/x/data", bytes: 20 * gigabyte, idleDays: 40, evidence: [.cacheTag],
            usedBy: "node(pid=4)", contents: [.init(name: "blob", bytes: gigabyte, isFolder: false)])
        let private_ = SentinelUnknownFolder(path: home.path + "/Documents", bytes: 30 * gigabyte, evidence: [.personal])
        let found = try await SentinelInvestigator(model: model, homeDirectory: home.path).investigate([folder, private_])
        let sent = await model.sent
        XCTAssertEqual(sent.count, 1)
        XCTAssertTrue(sent[0].contains("~/x/data") && sent[0].contains("cache_tag") && sent[0].contains("blob"))
        XCTAssertFalse(sent[0].contains(home.path))
        XCTAssertFalse(sent[0].contains("Documents"), "Personal folders are never sent")
        XCTAssertEqual(found.map(\.treatment), [.ask, .ask], "No answer means the user decides")
    }

    func testOnlyPersonalFoldersNeedNoModel() async throws {
        let model = FixedModel("")
        let found = try await SentinelInvestigator(model: model, homeDirectory: home.path)
            .investigate([.init(path: home.path + "/Documents", bytes: 1, evidence: [.personal])])
        let sent = await model.sent
        XCTAssertEqual(sent, [])
        XCTAssertEqual(found.map(\.treatment), [.ask])
    }

    func testSentinelKeepsOnlySuggestionsItCanProve() async throws {
        let cases: [(String, Set<SentinelUnknownFolder.Evidence>, String?, String, String, SentinelInvestigationTreatment)] = [
            ("proven", [.cacheTag], nil, "delete_cache", "high", .deleteCache),
            ("unproven", [], nil, "delete_cache", "high", .ask),
            ("busy", [.cacheTag], "node(pid=4)", "delete_cache", "high", .ask),
            ("unsure", [.cacheTag], nil, "delete_cache", "low", .ask),
            ("partial", [.cacheFolder, .partial], nil, "delete_cache", "high", .ask),
            ("old", [], nil, "trash", "high", .trash),
            ("repository", [.repository], nil, "trash", "high", .ask),
            ("tracked", [.trackedProject], nil, "trash", "high", .ask),
            ("kept", [], nil, "keep", "low", .keep),
        ]
        let answers = cases.enumerated().map { index, item in
            #"{"id":"f\#(index + 1)","what":"A \#(item.0)\nfolder","loses":"Time.","treatment":"\#(item.3)","confidence":"\#(item.4)"}"#
        }
        let extra = #"{"id":"f99","what":"x","loses":"x","treatment":"trash","confidence":"high"}"#
        let model = FixedModel(#"{"answers":[\#((answers + [extra]).joined(separator: ","))]}"#)
        let folders = cases.map {
            SentinelUnknownFolder(path: home.path + "/" + $0.0, bytes: gigabyte, evidence: $0.1, usedBy: $0.2)
        }
        let found = try await SentinelInvestigator(model: model, homeDirectory: home.path).investigate(folders)
        XCTAssertEqual(found.count, cases.count)
        for (finding, item) in zip(found, cases) {
            XCTAssertEqual(finding.treatment, item.5, item.0)
            XCTAssertEqual(finding.changedBecause == nil, item.5.rawValue == item.3, item.0)
            XCTAssertEqual(finding.what, "A \(item.0) folder", "Text from a model stays on one line")
        }
    }

    func testAnUnreadableAnswerIsAnError() async {
        do {
            _ = try await SentinelInvestigator(model: FixedModel("sorry"), homeDirectory: home.path)
                .investigate([.init(path: home.path + "/x", bytes: 1)])
            XCTFail("Expected an error")
        } catch {}
    }

    // MARK: Helpers

    private let gigabyte: Int64 = 1_000_000_000

    private func relative(_ path: String) -> String { String(path.dropFirst(home.path.count + 1)) }

    private func write(_ url: URL, _ text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Folder sizes in gigabytes, by path inside the home folder.
    private func find(_ tree: [String: [String: Int64]], covered: [String]) -> [SentinelUnknownFolder] {
        let home = home.path, unit = gigabyte
        return SentinelUnknownFolderFinder(
            homeDirectory: home, roots: [home], covered: covered.map { home + "/" + $0 }, minimumBytes: 10 * unit
        ) { path in
            let key = path == home ? "" : String(path.dropFirst(home.count + 1))
            guard let children = tree[key] else { return nil }
            let slices = children.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map {
                IndexedFolderSlice(
                    name: $0.key, path: path + "/" + $0.key, bytes: $0.value * unit, isDirectory: true, fileCount: 1, dirCount: 1)
            }
            let total = children.values.reduce(0, +) * unit
            return IndexedDirectoryListing(
                rootPath: path, totalBytes: total, fileCount: 1, dirCount: 1, restrictedCount: 0, children: slices)
        }.find(limit: 10)
    }

    private struct Recorded {
        let arguments: [String]
        let input: String
        let files: String
        func value(after option: String) -> String? {
            arguments.firstIndex(of: option).map { arguments[$0 + 1] }
        }
    }

    private func recorded() throws -> Recorded {
        func text(_ name: String) throws -> String {
            try String(contentsOf: home.appendingPathComponent(name), encoding: .utf8)
        }
        return Recorded(
            arguments: try text("arguments").components(separatedBy: "\u{1}").dropLast(), input: try text("input"),
            files: try text("files"))
    }

    private func reply(_ provider: SentinelModelProvider, script: String, timeout: TimeInterval = 20) async throws -> String {
        let tool = home.appendingPathComponent("tool")
        try write(tool, """
            #!/bin/sh
            printf '%s\\001' "$@" > '\(home.path)/arguments'
            cat > '\(home.path)/input'
            ls -A > '\(home.path)/files'
            \(script)
            """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return try await CommandLineModel(
            choice: SentinelModelChoice(provider: provider, model: "small"), executable: tool.path, timeout: timeout
        ).reply(system: "rules", user: "the facts", schema: Data("{}".utf8))
    }

    private func assertFails(
        _ provider: SentinelModelProvider, script: String, timeout: TimeInterval = 20, mentions text: String, line: UInt = #line
    ) async {
        do {
            _ = try await reply(provider, script: script, timeout: timeout)
            XCTFail("Expected an error", line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription, line: line)
        }
    }
}

private actor FixedModel: PlaybookModel {
    nonisolated let name = "fixed"
    private let answer: String
    private(set) var sent: [String] = []
    init(_ answer: String) { self.answer = answer }
    func reply(system: String, user: String, schema: Data) async throws -> String {
        sent.append(user)
        return answer
    }
}
