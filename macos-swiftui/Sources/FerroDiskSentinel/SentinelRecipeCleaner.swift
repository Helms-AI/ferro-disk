import FerroDiskIdentity
import FerroDiskScanner
import Foundation

/// The recipes that the user allowed to clean by themselves. Empty until the
/// user names one, so a recipe added by an update never starts cleaning.
public struct SentinelRecipePermissions: Sendable {
    private let file: URL

    public init(homeDirectory: String = NSHomeDirectory()) {
        file = AppFolders.current.settings(home: homeDirectory)
            .appendingPathComponent("sentinel/recipe-permissions.json")
    }

    /// A missing or damaged file allows nothing.
    public func allowed() -> Set<String> {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    public func allow(_ ids: Set<String>) throws { try save(allowed().union(ids)) }
    public func stop(_ ids: Set<String>) throws { try save(allowed().subtracting(ids)) }

    private func save(_ ids: Set<String>) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ids.sorted()).write(to: file, options: .atomic)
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

    public func clean(
        _ recipes: [SentinelRecipe], allowed: Set<String>, mode: SentinelGlobalMode, keeping kept: [String] = [],
        now: Date = Date()
    ) -> [SentinelRecipeCleanup] {
        guard mode == .guardedReclaim else { return [] }
        var runs = lastRuns()
        var done: [SentinelRecipeCleanup] = []
        for recipe in recipes where recipe.treatment == .clean && allowed.contains(recipe.id) {
            if let last = runs[recipe.id], now.timeIntervalSince(last) < Self.quietTime { continue }
            if recipe.paths.contains(where: { isKept($0, by: kept) }) { continue }
            // Look at what is running now. Cleaning the recipe before this one may have taken minutes.
            guard survey.run([recipe]).first?.state == .overLimit else { continue }
            runs[recipe.id] = now
            // Without this record it could clean again every few minutes.
            guard (try? save(runs)) != nil else { return done }
            let before = freeSpace()
            let problems = clean(recipe)
            done.append(SentinelRecipeCleanup(
                recipeId: recipe.id, recipeName: recipe.name, freedBytes: max(0, freeSpace() - before),
                problems: problems))
        }
        return done
    }

    private func clean(_ recipe: SentinelRecipe) -> [String] {
        if let cleaner = recipe.cleaner {
            do { _ = try executor.runToolAdapter(cleaner, dryRun: false) } catch { return [error.localizedDescription] }
            return []
        }
        return recipe.paths.filter { FileManager.default.fileExists(atPath: $0) }.flatMap { path -> [String] in
            if let reason = blockReason(path, proof: recipe.proof) { return ["\(path): \(reason)"] }
            return empty(path)
        }
    }

    // MARK: Checks

    private func isKept(_ path: String, by kept: [String]) -> Bool {
        kept.contains { raw in
            let keep = URL(fileURLWithPath: raw).standardizedFileURL.path
            return path == keep || path.hasPrefix(keep + "/") || keep.hasPrefix(path + "/")
        }
    }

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
                do { try fm.moveItem(atPath: "\(folder)/\(name)", toPath: "\(staging)/\(name)") } catch {
                    problems.append(error.localizedDescription)
                }
            }
            try fm.removeItem(atPath: staging)
        } catch { problems.append(error.localizedDescription) }
        return problems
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
