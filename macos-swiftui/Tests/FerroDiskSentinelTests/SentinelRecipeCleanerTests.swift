import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
@testable import FerroDiskSentinel
import Foundation
import XCTest

final class SentinelRecipeCleanerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("ferro-clean-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    // MARK: Permission

    func testNoRecipeMayCleanUntilTheUserNamesIt() throws {
        let permissions = SentinelRecipePermissions(homeDirectory: home.path)
        XCTAssertEqual(permissions.allowed(), [:])
        try permissions.allow([recipe(id: "node"), recipe(id: "rust")])
        try permissions.stop(["rust"])
        XCTAssertEqual(Set(permissions.allowed().keys), ["node"])
        try write(".config/ferrodisk/sentinel/recipe-permissions.json", "broken")
        XCTAssertEqual(permissions.allowed(), [:], "A damaged file allows nothing")
    }

    func testAnApprovalCoversOnlyWhatTheUserSaw() async throws {
        let permissions = SentinelRecipePermissions(homeDirectory: home.path)
        let seen = recipe(folders: ["cache", "more"])
        try permissions.allow([seen])
        func covers(_ changed: SentinelRecipe) -> Bool { permissions.allowed()["demo"]?.covers(changed) == true }
        XCTAssertTrue(covers(seen))
        XCTAssertTrue(covers(recipe()), "Fewer folders need no new answer")
        let wider = recipe(folders: ["cache", "more", "new"])
        XCTAssertFalse(covers(wider), "An update added a folder")
        XCTAssertFalse(covers(recipe(cleaner: .uvCache)), "An update changed how it cleans")

        XCTAssertEqual(permissions.needingNewAnswer(among: [wider, recipe(id: "other")]), [wider])
        let screen = Screen()
        let desk = SentinelAlertDesk(presenter: screen)
        await desk.askAgain(about: [wider])
        await desk.askAgain(about: [wider])
        XCTAssertEqual(screen.alerts.map(\.title), ["Demo"], "One reminder, not one every ten minutes")

        try write("new/file", "x")
        XCTAssertEqual(clean([wider], approved: [seen]), [])
        XCTAssertTrue(exists("new/file"))
        XCTAssertEqual(clean([wider], approved: [wider]).count, 1)
        XCTAssertFalse(exists("new/file"))
    }

    // MARK: Cleaning

    func testCleansAnAllowedRecipeAndKeepsItsFolder() throws {
        try write("cache/a/b/file", "x")
        try write("cache/.hidden", "x")
        try write("cache/CACHEDIR.TAG", "x")
        try write("beside/file", "x")
        let done = clean([recipe()])
        XCTAssertEqual(done.map(\.recipeId), ["demo"])
        XCTAssertEqual(done.first?.problems, [])
        XCTAssertEqual(done.first?.freedBytes, 700)
        XCTAssertEqual(try names("cache"), ["CACHEDIR.TAG"])
        XCTAssertTrue(exists("beside/file"))
    }

    func testEveryGuardKeepsTheFiles() throws {
        try write("cache/file", "x")
        let path = home.path + "/cache"
        XCTAssertEqual(clean([recipe()], approved: []), [], "Not allowed")
        XCTAssertEqual(clean([recipe()], mode: .observeOnly), [], "Only observing")
        XCTAssertEqual(clean([recipe()], mode: .autoTrash), [], "This mode may not delete for good")
        XCTAssertEqual(clean([recipe(.ask)]), [], "The user decides")
        XCTAssertEqual(clean([recipe(.keep)]), [], "The user keeps it")
        XCTAssertEqual(clean([recipe()], megabytes: 1), [], "Under its limit")
        XCTAssertEqual(clean([recipe()], probe: Probe(running: ["demo"])), [], "Its program is running")
        XCTAssertEqual(clean([recipe()], probe: Probe(open: path)), [], "A file is open")
        XCTAssertEqual(clean([recipe()], keeping: [path]), [], "Kept")
        XCTAssertEqual(clean([recipe()], keeping: [path + "/file"]), [], "Something inside is kept")
        XCTAssertEqual(clean([recipe()], keeping: [home.path]), [], "The folder above is kept")
        XCTAssertEqual(try names("cache"), ["file"])
    }

    func testWaitsADayBetweenCleanups() throws {
        try write("cache/file", "x")
        let start = Date()
        XCTAssertEqual(clean([recipe()], now: start).count, 1)
        try write("cache/file", "x")
        XCTAssertEqual(clean([recipe()], now: start + 23 * 3_600), [])
        XCTAssertEqual(clean([recipe()], now: start + 25 * 3_600).count, 1)
    }

    func testOldSizesNeverCauseASecondCleanup() throws {
        try write("cache/file", "x")
        let start = Date()
        XCTAssertEqual(clean([recipe()], now: start).count, 1)
        try write("cache/file", "x")
        XCTAssertEqual(clean([recipe()], measuredAt: start - 60, now: start + 90_000), [])
        XCTAssertEqual(clean([recipe()], measuredAt: start + 60, now: start + 90_000).count, 1)
    }

    func testStopsAsSoonAsTheUserChangesTheirMind() throws {
        try write("first/file", "x")
        try write("second/file", "x")
        let first = home.path + "/first", second = home.path + "/second"
        let both = SentinelRecipe(
            id: "demo", name: "Demo", area: .tools, treatment: .clean, aboveSizeMB: 1, note: "Gone.",
            paths: [first, second], busy: ["demo"], cleaner: nil)
        let done = SentinelRecipeCleaner(
            homeDirectory: home.path, processProbe: Probe(), runsFile: home.appendingPathComponent("runs.json"),
            freeSpace: { 0 }, size: { _ in 9_000_000 }
        ).clean([both]) {
            let firstIsGone = (try? FileManager.default.contentsOfDirectory(atPath: first))?.isEmpty == true
            return SentinelCleaningRules(
                isEnabled: true, mode: .guardedReclaim, allowed: ["demo": SentinelRecipeApproval(both)], kept: firstIsGone ? [second] : [])
        }
        XCTAssertEqual(done.first?.problems.count, 1)
        XCTAssertFalse(exists("first/file"))
        XCTAssertTrue(exists("second/file"))
    }

    func testCurrentRulesComeFromTheSavedSettings() throws {
        func rules() -> SentinelCleaningRules? { SentinelCleaningRules.current(homeDirectory: home.path) }
        XCTAssertNil(rules(), "Cleaning starts switched off")
        var config = SentinelConfig.default
        config.isEnabled = true
        config.globalMode = .guardedReclaim
        try SentinelProfileStore(homeDirectory: home.path).saveConfig(config)
        try SentinelRecipePermissions(homeDirectory: home.path).allow([recipe()])
        XCTAssertEqual(rules()?.allow(recipe()), true)
        let memory = AppFolders.current.support(home: home.path).appendingPathComponent("machine_memory.json")
        try FileManager.default.createDirectory(at: memory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: memory)
        XCTAssertNil(rules(), "Without the list of kept folders, nothing may be cleaned")
    }

    /// Everything real except the home folder: settings, index, running programs and deleting.
    func testTheGuardCleansFromSavedSettingsAndHonorsAFolderKeptLater() async throws {
        func fill() throws {
            try write("out/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
            try write("out/big", String(repeating: "x", count: 3_000_000))
        }
        try fill()
        try write(".config/ferrodisk/sentinel/recipes/out.toml", """
            schema_version = 1
            id = "out"
            name = "Out"
            area = "tools"
            treatment = "clean"
            above_size_mb = 1
            paths = ["~/out"]
            proof = ["cache_tag"]
            busy = ["no-such-program"]
            note = "It builds again."
            """)
        let index = home.appendingPathComponent("root.ferroidx")
        let observer = SentinelObserver(indexSnapshotURL: index, homeDirectory: home.path)
        func save() throws { try XCTUnwrap(VolumeDiskIndex.buildFull(rootPath: home.path)).save(to: index) }
        try save()
        XCTAssertEqual(observer.cleanRecipes(), [], "The guard is off")

        var config = SentinelConfig.default
        config.isEnabled = true
        config.globalMode = .guardedReclaim
        try SentinelProfileStore(homeDirectory: home.path).saveConfig(config)
        XCTAssertEqual(observer.cleanRecipes(), [], "Not allowed yet")
        let out = try XCTUnwrap(SentinelRecipeStore(homeDirectory: home.path).load().recipes.first { $0.id == "out" })
        try SentinelRecipePermissions(homeDirectory: home.path).allow([out])

        let memory = AppFolders.current.support(home: home.path).appendingPathComponent("machine_memory.json")
        let app = MachineMemoryStore(
            persistenceURL: memory, learnedRulesTomlURL: home.appendingPathComponent("learned.toml"))
        await app.recordDecision(path: home.path + "/out/big", label: "Big", approved: false)
        XCTAssertEqual(observer.cleanRecipes(), [], "The user keeps something in it")
        XCTAssertTrue(exists("out/big"))

        await app.recordDecision(path: home.path + "/out/big", label: "Big", approved: true)
        XCTAssertEqual(observer.cleanRecipes().map(\.problems), [[]])
        XCTAssertEqual(try names("out"), ["CACHEDIR.TAG"])
    }

    func testNeverFollowsALinkOutOfTheFolder() throws {
        try write("precious/file", "x")
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("cache"), withDestinationURL: home.appendingPathComponent("precious"))
        XCTAssertEqual(clean([recipe()]).first?.problems.isEmpty, false)
        XCTAssertTrue(exists("precious/file"))

        try FileManager.default.removeItem(at: home.appendingPathComponent("cache"))
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("cache"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.appendingPathComponent("cache/link"), withDestinationURL: home.appendingPathComponent("precious"))
        XCTAssertEqual(clean([recipe()], now: Date() + 90_000).first?.problems, [])
        XCTAssertEqual(try names("cache"), [])
        XCTAssertTrue(exists("precious/file"))
    }

    func testARememberedFolderMustStillBeACache() throws {
        try write("cache/file", "x")
        let remembered = recipe(proof: [.cacheTag])
        XCTAssertEqual(clean([remembered]).first?.problems.isEmpty, false)
        XCTAssertTrue(exists("cache/file"))
        try write("cache/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
        XCTAssertEqual(clean([remembered], now: Date() + 90_000).first?.problems, [])
        XCTAssertFalse(exists("cache/file"))
    }

    func testEmptiesReadOnlyFolders() throws {
        try write("cache/locked/file", "x")
        try write("cache/open/locked/file", "x")
        for folder in ["cache/locked", "cache/open/locked"] {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o555], ofItemAtPath: home.appendingPathComponent(folder).path)
        }
        XCTAssertEqual(clean([recipe()]).first?.problems, [])
        XCTAssertEqual(try names("cache"), [])
    }

    func testAnOfficialCleanerReplacesDeleting() throws {
        try write("cache/file", "x")
        let tools = Tools()
        XCTAssertEqual(clean([recipe(cleaner: .uvCache)], executor: tools).first?.problems, [])
        XCTAssertEqual(tools.ran, [.uvCache])
        XCTAssertTrue(exists("cache/file"))
        tools.fails = true
        let failed = clean([recipe(cleaner: .uvCache)], executor: tools, now: Date() + 90_000)
        XCTAssertEqual(failed.first?.problems.isEmpty, false)
    }

    func testAFailedToolIsAnError() throws {
        XCTAssertEqual(try LiveSentinelExecutor.run("/bin/echo", ["hello"]), "hello")
        XCTAssertThrowsError(try LiveSentinelExecutor.run("/usr/bin/false", []))
        XCTAssertTrue(
            try LiveSentinelExecutor.run("/usr/bin/printenv", ["HOMEBREW_NO_AUTOREMOVE"]) == "1", "Installed apps stay")
        XCTAssertThrowsError(try LiveSentinelExecutor.run("/no/such/tool", []))
    }

    func testCleanupsAreReportedAndKeptInTheHistory() async throws {
        let screen = Screen()
        let good = SentinelRecipeCleanup(recipeId: "node", recipeName: "Node.js packages", freedBytes: 2_000_000_000, problems: [])
        let bad = SentinelRecipeCleanup(recipeId: "uv", recipeName: "uv", freedBytes: 0, problems: ["uv is not installed."])
        await SentinelAlertDesk(presenter: screen).report([good, bad])
        XCTAssertEqual(screen.alerts.map(\.title), ["Node.js packages", "uv"])
        XCTAssertEqual(screen.alerts.map(\.body), ["Cleaned up about 2 GB.", "Could not clean up everything. uv is not installed."])

        let history = home.appendingPathComponent("history.json")
        let pipeline = SentinelGuardedPipeline(
            homeDirectory: home.path, historyFileURL: history, eventsLogURL: home.appendingPathComponent("events.jsonl"))
        await pipeline.record([good, bad])
        let text = try String(contentsOf: history, encoding: .utf8)
        XCTAssertTrue(text.contains("Node.js packages") && text.contains("2000000000"))
        let events = await pipeline.readRecentEvents()
        XCTAssertEqual(Set(events.map(\.profileId)), ["node", "uv"])
    }

    func testEveryCleanableRecipeThatComesWithTheAppCanClean() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let recipes = SentinelRecipeStore(
            bundledDirectory: repository.appendingPathComponent("sentinel-recipes"),
            rulesDirectory: repository.appendingPathComponent("rules/filesystem/macos"), homeDirectory: home.path
        ).load().recipes.filter { $0.treatment == .clean }
        XCTAssertEqual(recipes.count, 17)
        for recipe in recipes {
            for path in recipe.paths {
                XCTAssertTrue(path.hasPrefix(home.path + "/"), "\(recipe.id): \(path)")
                try write(String(path.dropFirst(home.path.count + 1)) + "/file", "x")
            }
        }
        let done = clean(recipes, megabytes: 1_000_000)
        XCTAssertEqual(done.map(\.recipeId), recipes.map(\.id))
        XCTAssertEqual(done.flatMap(\.problems), [])
    }

    // MARK: Busy programs

    func testScriptsAreKnownByTheirOwnName() {
        func name(_ arguments: String...) -> String? { DarwinProcessProbe.scriptName(in: arguments) }
        XCTAssertEqual(name("node", "/opt/homebrew/bin/npm", "install"), "npm")
        XCTAssertEqual(name("node", "/x/npm/bin/npm-cli.js", "ci"), "npm")
        XCTAssertEqual(name("node", "--max-old-space-size=4096", "/x/pnpm.cjs"), "pnpm")
        XCTAssertEqual(name("/usr/bin/python3", "-m", "pip", "install"), "pip")
        XCTAssertNil(name("node"))
        XCTAssertNil(name("python3", "-c", "print(1)"))
    }

    func testTheLiveProbeFindsARunningScript() throws {
        try write("pnpm.cjs", "sleep 20; true")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [home.path + "/pnpm.cjs"]
        try process.run()
        defer { process.terminate() }
        var found: [String] = []
        for _ in 0..<20 where found.isEmpty {
            found = DarwinProcessProbe().runningPrograms(named: ["pnpm"])
            if found.isEmpty { Thread.sleep(forTimeInterval: 0.1) }
        }
        XCTAssertEqual(found, ["pnpm"])
    }

    func testARunningProgramCountsAsUseOfItsOwnFolder() throws {
        try write("cache/CACHEDIR.TAG", "x")
        let program = home.appendingPathComponent("cache/tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: program)
        let process = Process()
        process.executableURL = program
        process.arguments = ["20"]
        try process.run()
        defer { process.terminate() }
        XCTAssertNotNil(DarwinProcessProbe().openHandleHolder(forPath: home.path + "/cache"))
    }

    // MARK: Remembering

    func testAnswersBecomeRecipes() throws {
        try write("out/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
        try write("films \"raw\"/a", "x")
        let store = SentinelRecipeStore(bundledDirectory: nil, rulesDirectory: nil, homeDirectory: home.path)
        let cache = try store.remember(home.path + "/out", as: .clean, aboveGigabytes: 10, note: "It builds again.")
        XCTAssertEqual(cache.treatment, .clean)
        XCTAssertEqual(cache.proof, [.cacheTag])
        XCTAssertEqual(cache.aboveSizeMB, 10_240)
        let films = try store.remember(home.path + "/films \"raw\"", as: .keep, aboveGigabytes: 10, note: "My \"own\" films.")
        let loaded = store.load()
        XCTAssertEqual(loaded.rejected, [])
        XCTAssertEqual(Set(loaded.recipes.map(\.id)), [cache.id, films.id])
        XCTAssertEqual(loaded.recipes.first { $0.id == films.id }, films)

        let changed = try store.remember(home.path + "/out", as: .ask, aboveGigabytes: 20, note: "Ask me.")
        XCTAssertEqual(changed.id, cache.id, "A new answer replaces the old one")
        XCTAssertEqual(store.load().recipes.count, 2)
    }

    func testOnlyAProvenCacheCanBeRememberedAsCleanable() throws {
        try write("work/file", "x")
        try write("out/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
        try write("out/sub/file", "x")
        let store = SentinelRecipeStore(bundledDirectory: nil, rulesDirectory: nil, homeDirectory: home.path)
        XCTAssertThrowsError(try store.remember(home.path + "/work", as: .clean, aboveGigabytes: 10, note: "x"))
        XCTAssertThrowsError(try store.remember(home.path, as: .ask, aboveGigabytes: 10, note: "x"))
        XCTAssertThrowsError(try store.remember(home.path + "/work", as: .ask, aboveGigabytes: 10, note: "a\nb"))
        XCTAssertThrowsError(try store.remember(home.path + "/missing", as: .ask, aboveGigabytes: 10, note: "x"))
        _ = try store.remember(home.path + "/out", as: .clean, aboveGigabytes: 10, note: "x")
        XCTAssertThrowsError(
            try store.remember(home.path + "/out/sub", as: .ask, aboveGigabytes: 10, note: "x"), "Already covered")
        XCTAssertEqual(store.load().recipes.count, 1)
    }

    func testAnIgnoredFolderIsACacheOnlyIfItsNameSaysSo() throws {
        try write("app/package.json", "{}")
        try write("app/.gitignore", "data\nnode_modules\n")
        try write("app/data/results.db", "x")
        try write("app/node_modules/a", "x")
        XCTAssertTrue(SentinelUnknownFolder.git(["init", "-q"], in: home.path + "/app"))
        func evidence(_ name: String) -> Set<SentinelUnknownFolder.Evidence> {
            SentinelUnknownFolder.cacheEvidence(of: home.path + "/app/" + name, homeDirectory: home.path)
        }
        XCTAssertEqual(evidence("node_modules"), [.buildOutput])
        XCTAssertEqual(evidence("data"), [], "Git ignores private data and databases too")
    }

    func testKeptRecipesAreNotReported() throws {
        try write("cache/file", "x")
        let survey = SentinelRecipeSurvey(processProbe: Probe()) { _ in 9_000_000_000 }
        XCTAssertEqual(survey.run([recipe(.keep)]), [])
    }

    // MARK: Helpers

    private func write(_ path: String, _ text: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path)
    }

    private func names(_ path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(path).path).sorted()
    }

    private func recipe(
        _ treatment: SentinelRecipeTreatment = .clean, id: String = "demo", folders: [String] = ["cache"],
        cleaner: SentinelToolAdapter? = nil, proof: Set<SentinelUnknownFolder.Evidence> = []
    ) -> SentinelRecipe {
        SentinelRecipe(
            id: id, name: "Demo", area: .tools, treatment: treatment, aboveSizeMB: 100, note: "Gone.",
            paths: folders.map { home.path + "/" + $0 }, busy: ["demo"], cleaner: cleaner, proof: proof)
    }

    private func clean(
        _ recipes: [SentinelRecipe], approved: [SentinelRecipe]? = nil, mode: SentinelGlobalMode = .guardedReclaim,
        megabytes: Int64 = 500, probe: Probe = Probe(), executor: any SentinelFileExecutor = Tools(),
        keeping: [String] = [], measuredAt: Date = Date() + 1_000_000, now: Date = Date()
    ) -> [SentinelRecipeCleanup] {
        let space = Space()
        let allowed = Dictionary(uniqueKeysWithValues: (approved ?? recipes).map { ($0.id, SentinelRecipeApproval($0)) })
        return SentinelRecipeCleaner(
            homeDirectory: home.path, processProbe: probe, executor: executor,
            runsFile: home.appendingPathComponent("runs.json"), freeSpace: { space.next() }, size: { _ in megabytes * 1_048_576 }
        ).clean(recipes, measuredAt: measuredAt, now: now) {
            SentinelCleaningRules(isEnabled: true, mode: mode, allowed: allowed, kept: keeping)
        }
    }
}

/// Free space that grows by 700 bytes each time it is read.
private final class Space: @unchecked Sendable {
    private var free: Int64 = 0
    func next() -> Int64 {
        free += 700
        return free
    }
}

private final class Screen: SentinelAlertPresenter, @unchecked Sendable {
    var alerts: [SentinelAlert] = []
    func present(_ alert: SentinelAlert) { alerts.append(alert) }
}

private struct Probe: SentinelProcessProbe {
    var running: Set<String> = []
    var open: String?
    func openHandleHolder(forPath path: String) -> String? { path == open ? "editor(pid=9)" : nil }
    func activeBuildProcesses() -> [String] { [] }
    func hasMountedDiskImage(underPath path: String) -> Bool { false }
    func runningPrograms(named names: Set<String>) -> [String] { running.intersection(names).sorted() }
}

private final class Tools: SentinelFileExecutor, @unchecked Sendable {
    var ran: [SentinelToolAdapter] = []
    var fails = false
    func trashItem(atPath path: String) throws { XCTFail("Recipes never use the Trash") }
    func unlinkCacheItem(atPath path: String) throws { XCTFail("Not used") }
    func removeLinkedWorktree(atPath path: String) throws { XCTFail("Not used") }
    func runToolAdapter(_ adapter: SentinelToolAdapter, dryRun: Bool) throws -> String {
        if fails { throw SentinelRecipeError.invalid("The tool failed.") }
        ran.append(adapter)
        return ""
    }
}
