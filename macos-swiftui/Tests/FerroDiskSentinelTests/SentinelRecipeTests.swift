@testable import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelRecipeTests: XCTestCase {
    private var root: URL!
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-recipes-\(UUID().uuidString)", isDirectory: true)
        for folder in ["recipes", "rules/development", "user", "home"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try write("rules/development/dev.demo.toml", rule())
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    // MARK: Loading

    func testARecipeTakesItsFoldersAndProgramsFromVerifiedRules() throws {
        try write("recipes/demo.toml", recipe())
        let loaded = store().load()
        XCTAssertEqual(loaded.rejected, [])
        let demo = try XCTUnwrap(loaded.recipes.first)
        XCTAssertEqual(demo.paths, ["/Users/test/Library/Caches/demo", "/Users/test/.demo/cache"])
        XCTAssertEqual(demo.busy, ["Demo App", "demo"])
        XCTAssertEqual(demo.treatment, .clean)
        XCTAssertEqual(demo.aboveSizeMB, 2_048)
    }

    func testOnlyVerifiedRulesOrAnOfficialCleanerMayClean() throws {
        let unsafe = [
            "paths": recipe(replacing: #"rules = ["dev.demo"]"#, with: #"paths = ["~/stuff"]"#),
            "mixed": recipe(replacing: #"busy ="#, with: "paths = [\"~/stuff\"]\nbusy ="),
            "missing": recipe(replacing: "dev.demo", with: "dev.nope"),
            "escape": recipe(replacing: "dev.demo", with: "../dev.demo"),
            "no-limit": recipe(replacing: "above_size_mb = 2048", with: "above_size_mb = 0"),
            "typo": recipe(replacing: "busy =", with: "bussy ="),
            "shell": recipe(replacing: "busy =", with: "cleaner = \"rm -rf ~\"\nbusy ="),
            "newer": recipe(replacing: "schema_version = 1", with: "schema_version = 2"),
        ]
        for (name, text) in unsafe { try write("recipes/\(name).toml", text) }
        let loaded = store().load()
        XCTAssertEqual(loaded.recipes, [])
        XCTAssertEqual(loaded.rejected.count, unsafe.count)
    }

    func testRulesThatDoNotCoverTheWholeFolderCannotClean() throws {
        let partial = [
            "filter": rule().replacingOccurrences(of: "kind = \"all\"", with: "kind = \"olderThan\"\ndays = 7"),
            "children": rule().replacingOccurrences(
                of: "[matcher]", with: "[[roots]]\ntemplate = \"${home}/x\"\nkind = \"children\"\n\n[matcher]"),
            "unverified": rule().replacingOccurrences(of: "\"verified\"", with: "\"draft\""),
            "variable": rule().replacingOccurrences(of: "${home}", with: "${temp}"),
        ]
        for (name, text) in partial {
            try write("rules/development/dev.\(name).toml", text)
            try write("recipes/\(name).toml", recipe(replacing: "dev.demo", with: "dev.\(name)"))
        }
        let loaded = store().load()
        XCTAssertEqual(loaded.recipes, [])
        XCTAssertEqual(loaded.rejected.count, partial.count)
    }

    func testAskRecipesMayNameAnyOrdinaryFolder() throws {
        func ask(_ path: String) -> String {
            recipe(replacing: #"rules = ["dev.demo"]"#, with: "paths = [\"\(path)\"]")
                .replacingOccurrences(of: "\"clean\"", with: "\"ask\"")
        }
        try write("recipes/good.toml", ask("~/models"))
        for (name, path) in ["home": "~", "up": "~/a/../..", "glob": "~/*", "system": "/System/Library", "relative": "x"] {
            try write("recipes/\(name).toml", ask(path))
        }
        let loaded = store().load()
        XCTAssertEqual(loaded.recipes.map(\.paths), [["/Users/test/models"]])
        XCTAssertEqual(loaded.rejected.count, 5)
    }

    func testTheUsersRecipeReplacesTheBundledOne() throws {
        try write("recipes/demo.toml", recipe())
        try write("user/demo.toml", recipe(replacing: "2048", with: "9000"))
        XCTAssertEqual(store().load().recipes.map(\.aboveSizeMB), [9_000])
    }

    func testEveryBundledRecipeIsValid() throws {
        let loaded = SentinelRecipeStore(
            bundledDirectory: repository.appendingPathComponent("sentinel-recipes"),
            rulesDirectory: repository.appendingPathComponent("rules/filesystem/macos"),
            userDirectory: root.appendingPathComponent("user"), homeDirectory: "/Users/test").load()
        XCTAssertEqual(loaded.rejected.map { "\($0.filePath): \($0.reason)" }, [])
        XCTAssertEqual(Set(loaded.recipes.map(\.area)), Set(SentinelRecipeArea.allCases))
        for id in ["go", "rust", "node", "python", "docker", "xcode", "ollama-models"] {
            XCTAssertTrue(loaded.recipes.contains { $0.id == id }, id)
        }
        for recipe in loaded.recipes {
            XCTAssertTrue(recipe.note.hasSuffix("."), recipe.id)
            XCTAssertLessThanOrEqual(recipe.note.count, 140, recipe.id)
        }
        // A folder inside another recipe's folder would be counted twice.
        let folders = loaded.recipes.flatMap { recipe in recipe.paths.map { (recipe.id, $0) } }
        for (id, path) in folders {
            for (other, parent) in folders where (id, path) != (other, parent) {
                XCTAssertFalse(path == parent || path.hasPrefix(parent + "/"), "\(id) \(path) is inside \(other)")
            }
        }
    }

    // MARK: Survey

    func testSurveyComparesSizesWithLimitsAndNamesWhatIsBusy() throws {
        let present = ["over", "under", "busy", "open", "unknown"]
        for name in present { try write("home/\(name)/file", "x") }
        let sizes: [String: Int64] = ["over": 3_000, "under": 10, "busy": 4_000, "open": 5_000, "absent": 9_000]
            .mapValues { $0 * 1_048_576 }
        let recipes = (present + ["absent"]).map { name in
            SentinelRecipe(
                id: name, name: name, area: .tools, treatment: .ask, aboveSizeMB: 2_048, note: "Gone.",
                paths: [home(name)], busy: ["\(name)-tool"], cleaner: nil)
        }
        let survey = SentinelRecipeSurvey(
            processProbe: ProgramProbe(running: ["busy-tool"], open: [home("open"): "editor(pid=9)"])
        ) { sizes[URL(fileURLWithPath: $0).lastPathComponent] }
        let found = survey.run(recipes)

        XCTAssertEqual(found.map(\.recipe.id), ["open", "busy", "over", "under", "unknown"], "Largest first")
        XCTAssertEqual(found.map(\.state), [.busy, .busy, .overLimit, .underLimit, .unmeasured])
        XCTAssertEqual(found.map(\.busyWith), [["editor(pid=9)"], ["busy-tool"], [], [], []])
        XCTAssertEqual(found.first?.folders.map(\.path), [home("open")])
    }

    func testTheLiveProbeFindsARunningProgramByName() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["20"]
        try process.run()
        defer { process.terminate() }
        XCTAssertEqual(DarwinProcessProbe().runningPrograms(named: ["sleep", "no-such-program"]), ["sleep"])
    }

    func testFerroDiskWatchingAFolderDoesNotMakeItBusy() {
        XCTAssertFalse(DarwinProcessProbe.countsAsUse(process: "ferrodisk-sentinel", isFolder: true))
        XCTAssertFalse(DarwinProcessProbe.countsAsUse(process: "FerroDisk", isFolder: true))
        XCTAssertTrue(DarwinProcessProbe.countsAsUse(process: "ferrodisk-indexer", isFolder: false))
        XCTAssertTrue(DarwinProcessProbe.countsAsUse(process: "Docker", isFolder: true))
        XCTAssertTrue(DarwinProcessProbe.countsAsUse(process: nil, isFolder: true))
    }

    // MARK: Helpers

    private func home(_ name: String) -> String { root.appendingPathComponent("home/\(name)").path }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func store() -> SentinelRecipeStore {
        SentinelRecipeStore(
            bundledDirectory: root.appendingPathComponent("recipes"),
            rulesDirectory: root.appendingPathComponent("rules"),
            userDirectory: root.appendingPathComponent("user"), homeDirectory: "/Users/test")
    }

    private func recipe(replacing old: String = "", with new: String = "") -> String {
        let text = """
            # A comment
            schema_version = 1
            id = "demo"
            name = "Demo"
            area = "tools"
            treatment = "clean"
            above_size_mb = 2048
            rules = ["dev.demo"]
            busy = ["demo"] # the command
            note = "Demo downloads it again."
            """
        return old.isEmpty ? text : text.replacingOccurrences(of: old, with: new)
    }

    private func rule() -> String {
        """
        id = "dev.demo"
        schema_version = 3
        required_stopped_processes = [
          "Demo App",
        ]

        [[applicability]]
        kind = "anyOf"
        items = [
          { kind = "executableAvailable", names = ["demo"] },
          { kind = "anyRootExists" },
        ]

        [[roots]]
        template = "${user_library}/Caches/demo"

        [[roots]]
        template = "${home}/.demo/cache"
        verified_rebuildable = true

        [matcher]
        kind = "all"

        [execution]
        kind = "deleteWholeRoot"

        [verification]
        lifecycle = "verified"
        evidence = "See # 4 in [the docs]"
        references = ["https://example.com/#cache"]
        """
    }
}

private struct ProgramProbe: SentinelProcessProbe {
    let running: Set<String>
    let open: [String: String]
    func openHandleHolder(forPath path: String) -> String? { open[path] }
    func activeBuildProcesses() -> [String] { [] }
    func hasMountedDiskImage(underPath path: String) -> Bool { false }
    func runningPrograms(named names: Set<String>) -> [String] { running.intersection(names).sorted() }
}
