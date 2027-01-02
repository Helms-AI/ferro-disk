import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
import Foundation

/// What the user saw when they let a recipe clean by itself.
public struct SentinelRecipeApproval: Codable, Sendable, Equatable {
    public let folders: Set<String>
    let cleaner: SentinelToolAdapter?

    public init(_ recipe: SentinelRecipe) {
        folders = Set(recipe.paths)
        cleaner = recipe.cleaner
    }

    public func covers(_ recipe: SentinelRecipe) -> Bool {
        cleaner == recipe.cleaner && folders.isSuperset(of: recipe.paths)
    }
}

extension SentinelRecipe {
    /// Whether one of its folders is, holds or lies in a path the user keeps.
    public func isKept(by kept: [String]) -> Bool {
        paths.contains { path in
            kept.contains { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
        }
    }
}

/// The recipes that the user allowed to clean by themselves. Empty until the
/// user names one, so a recipe added by an update never starts cleaning.
public struct SentinelRecipePermissions: Sendable {
    private let file: URL

    public init(homeDirectory: String = NSHomeDirectory()) {
        file = AppFolders.current.settings(home: homeDirectory)
            .appendingPathComponent("sentinel/recipe-permissions.json")
    }

    /// A missing or damaged file allows nothing.
    public func allowed() -> [String: SentinelRecipeApproval] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: SentinelRecipeApproval].self, from: $0) } ?? [:]
    }

    public func allow(_ recipes: [SentinelRecipe]) throws {
        try save(allowed().merging(recipes.map { ($0.id, SentinelRecipeApproval($0)) }) { $1 })
    }

    public func stop(_ ids: Set<String>) throws { try save(allowed().filter { !ids.contains($0.key) }) }

    /// Allowed recipes that changed since, so they wait for the user.
    public func needingNewAnswer(among recipes: [SentinelRecipe]) -> [SentinelRecipe] {
        let allowed = allowed()
        return recipes.filter { $0.treatment == .clean && allowed[$0.id]?.covers($0) == false }
    }

    private func save(_ approvals: [String: SentinelRecipeApproval]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(approvals).write(to: file, options: .atomic)
    }
}

/// What the user allows at this moment.
public struct SentinelCleaningRules: Sendable {
    let allowed: [String: SentinelRecipeApproval]
    let kept: [String]

    init?(isEnabled: Bool, mode: SentinelGlobalMode, allowed: [String: SentinelRecipeApproval], kept: [String]) {
        guard isEnabled, mode == .guardedReclaim else { return nil }
        self.allowed = allowed
        self.kept = kept.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Nil if cleaning is off, or if a settings file can't be read.
    public static func current(homeDirectory: String) -> SentinelCleaningRules? {
        guard let config = try? SentinelProfileStore(homeDirectory: homeDirectory).readConfig(),
              let kept = try? MachineMemoryStore.keptPaths(homeDirectory: homeDirectory) else { return nil }
        return SentinelCleaningRules(
            isEnabled: config.isEnabled, mode: config.globalMode,
            allowed: SentinelRecipePermissions(homeDirectory: homeDirectory).allowed(), kept: kept)
    }

    func allow(_ recipe: SentinelRecipe) -> Bool {
        allowed[recipe.id]?.covers(recipe) == true && !recipe.isKept(by: kept)
    }
}

public struct SentinelRecipeCleanup: Codable, Sendable, Equatable {
    public let recipeId: String
    public let recipeName: String
    /// Change in free space, so other programs can make it a little off.
    public let freedBytes: Int64
    public let problems: [String]
}

/// Cleans the allowed recipes that are over their limit. Deletes for good.
public struct SentinelRecipeCleaner: Sendable {
    private static let quietTime: TimeInterval = 24 * 3_600
    private static let stagingPrefix = ".ferrodisk-removing-"

    private let home: String
    private let processProbe: any SentinelProcessProbe
    private let executor: any SentinelFileExecutor
    private let runsFile: URL
    private let freeSpace: @Sendable () -> Int64
    private let survey: SentinelRecipeSurvey

    public init(
        homeDirectory: String = NSHomeDirectory(), processProbe: any SentinelProcessProbe = DarwinProcessProbe(),
        executor: any SentinelFileExecutor = LiveSentinelExecutor(), runsFile: URL? = nil,
        freeSpace: @escaping @Sendable () -> Int64 = { VolumeSpaceReader.read(atPath: "/")?.availableBytes ?? 0 },
        size: @escaping @Sendable (String) -> Int64?
    ) {
        home = homeDirectory
        self.processProbe = processProbe
        self.executor = executor
        self.runsFile = runsFile ?? SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory)
            .appendingPathComponent("sentinel-recipe-runs.json")
        self.freeSpace = freeSpace
        survey = SentinelRecipeSurvey(processProbe: processProbe, size: size)
    }

    /// Reads `rules` again before each folder, because a cleanup can take
    /// minutes and the user may change their mind meanwhile. `measuredAt` is the
    /// age of the sizes.
    public func clean(
        _ recipes: [SentinelRecipe], measuredAt: Date = Date(), now: Date = Date(),
        rules: @Sendable () -> SentinelCleaningRules?
    ) -> [SentinelRecipeCleanup] {
        var runs = lastRuns()
        var done: [SentinelRecipeCleanup] = []
        for recipe in recipes where recipe.treatment == .clean {
            // Sizes from before the last cleanup would empty the folder again every day.
            if let last = runs[recipe.id], now.timeIntervalSince(last) < Self.quietTime || measuredAt <= last { continue }
            guard rules()?.allow(recipe) == true else { continue }
            // Look at what is running now. Cleaning the recipe before this one may have taken minutes.
            guard survey.run([recipe]).first?.state == .overLimit else { continue }
            runs[recipe.id] = now
            // Without this record it could clean again every few minutes.
            guard (try? save(runs)) != nil else { return done }
            let before = freeSpace()
            let problems = clean(recipe, rules: rules)
            done.append(SentinelRecipeCleanup(
                recipeId: recipe.id, recipeName: recipe.name, freedBytes: max(0, freeSpace() - before),
                problems: problems))
        }
        return done
    }

    private func clean(_ recipe: SentinelRecipe, rules: @Sendable () -> SentinelCleaningRules?) -> [String] {
        if let cleaner = recipe.cleaner {
            do { _ = try executor.runToolAdapter(cleaner, dryRun: false) } catch { return [error.localizedDescription] }
            return []
        }
        var problems: [String] = []
        for path in recipe.paths where FileManager.default.fileExists(atPath: path) {
            guard rules()?.allow(recipe) == true else { return problems + ["Stopped, because you changed what may be cleaned."] }
            if let user = survey.busyWith(recipe).first { return problems + ["Stopped, because \(user) started using it."] }
            if let reason = blockReason(path, proof: recipe.proof) {
                problems.append("\(path): \(reason)")
            } else {
                problems += empty(path)
            }
        }
        return problems
    }

    // MARK: Checks

    private func blockReason(_ path: String, proof: Set<SentinelUnknownFolder.Evidence>) -> String? {
        if let reason = FerroSafetyPolicy.blockReason(for: path, homeDirectory: home) { return reason }
        if let reason = SentinelCloudStorageGuard.blockReason(forPath: path, homeDirectory: home) { return reason }
        if crossesLink(path) { return "It is reached through a link, so the files may belong somewhere else." }
        if processProbe.hasMountedDiskImage(underPath: path) { return "A disk image in it is mounted." }
        if !proof.isEmpty, proof.isDisjoint(with: SentinelUnknownFolder.cacheEvidence(of: path, homeDirectory: home)) {
            return "Nothing proves any more that it is a cache."
        }
        return nil
    }

    private func crossesLink(_ path: String) -> Bool {
        var url = URL(fileURLWithPath: path)
        while url.path != home, url.path != "/" {
            let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            if type != .typeDirectory { return true }
            url.deleteLastPathComponent()
        }
        return false
    }

    // MARK: Removing

    /// Moves everything aside first, which is instant. A program that starts
    /// meanwhile then finds an empty cache, not one that is half gone.
    private func empty(_ folder: String) -> [String] {
        let fm = FileManager.default
        let staging = "\(folder)/\(Self.stagingPrefix)\(UUID().uuidString)"
        var problems: [String] = []
        do {
            let names = try fm.contentsOfDirectory(atPath: folder).filter { $0 != "CACHEDIR.TAG" }
            try fm.createDirectory(atPath: staging, withIntermediateDirectories: false)
            for name in names {
                let item = "\(folder)/\(name)"
                do { try unlocking(item) { try fm.moveItem(atPath: item, toPath: "\(staging)/\(name)") } } catch {
                    problems.append(error.localizedDescription)
                }
            }
            try unlocking(staging) { try fm.removeItem(atPath: staging) }
        } catch { problems.append(error.localizedDescription) }
        return problems
    }

    /// Some tools make their folders read-only, which stops them from being
    /// moved or deleted. Never follows a link.
    private func unlocking(_ path: String, _ action: () throws -> Void) throws {
        do { try action() } catch {
            let inside = (FileManager.default.enumerator(atPath: path)?.compactMap { $0 as? String } ?? []).map { "\(path)/\($0)" }
            for folder in [path] + inside {
                var info = stat()
                guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_mode & S_IWUSR == 0 else { continue }
                chmod(folder, info.st_mode & 0o7777 | S_IWUSR)
            }
            try action()
        }
    }

    // MARK: Runs

    private func lastRuns() -> [String: Date] {
        (try? Data(contentsOf: runsFile)).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
    }

    private func save(_ runs: [String: Date]) throws {
        try FileManager.default.createDirectory(
            at: runsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(runs).write(to: runsFile, options: .atomic)
    }
}
