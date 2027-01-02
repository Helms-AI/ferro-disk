import FerroDiskScanner
import Foundation

public enum SentinelRecipeState: String, Codable, Sendable {
    case underLimit = "under_limit"
    case overLimit = "over_limit"
    /// Over its limit, but something is using it.
    case busy
    /// The index has no size for it yet.
    case unmeasured
}

public struct SentinelRecipeFinding: Codable, Sendable, Equatable {
    public struct Folder: Codable, Sendable, Equatable {
        public let path: String
        public let bytes: Int64

        public init(path: String, bytes: Int64) {
            self.path = path
            self.bytes = bytes
        }
    }

    public let recipe: SentinelRecipe
    public let state: SentinelRecipeState
    public let bytes: Int64
    public let folders: [Folder]
    public let busyWith: [String]

    public init(
        recipe: SentinelRecipe, state: SentinelRecipeState, bytes: Int64, folders: [Folder], busyWith: [String]
    ) {
        self.recipe = recipe
        self.state = state
        self.bytes = bytes
        self.folders = folders
        self.busyWith = busyWith
    }
}

/// Measures every recipe whose folders exist. Changes nothing.
public struct SentinelRecipeSurvey: Sendable {
    private let processProbe: any SentinelProcessProbe
    private let size: @Sendable (String) -> Int64?

    public init(
        processProbe: any SentinelProcessProbe = DarwinProcessProbe(),
        size: @escaping @Sendable (String) -> Int64?
    ) {
        self.processProbe = processProbe
        self.size = size
    }

    /// Largest first. Recipes without any folder on this Mac are left out.
    public func run(_ recipes: [SentinelRecipe]) -> [SentinelRecipeFinding] {
        let running = Set(processProbe.runningPrograms(named: Set(recipes.flatMap(\.busy))))
        let open = processProbe.openPathSnapshot()
        return recipes.filter { $0.treatment != .keep }.compactMap { finding(for: $0, running: running, open: open) }
            .sorted { ($0.bytes, $1.recipe.id) > ($1.bytes, $0.recipe.id) }
    }

    /// What is using the recipe's folders now.
    func busyWith(_ recipe: SentinelRecipe) -> [String] {
        busyWith(
            recipe, present: recipe.paths.filter { FileManager.default.fileExists(atPath: $0) },
            running: Set(processProbe.runningPrograms(named: Set(recipe.busy))), open: processProbe.openPathSnapshot())
    }

    private func busyWith(
        _ recipe: SentinelRecipe, present: [String], running: Set<String>, open: SentinelOpenPathSnapshot?
    ) -> [String] {
        let holders = present.compactMap { path in
            open.map { $0.holder(forPath: path) } ?? processProbe.openHandleHolder(forPath: path)
        }
        return running.intersection(recipe.busy).sorted() + Set(holders).sorted()
    }

    private func finding(
        for recipe: SentinelRecipe, running: Set<String>, open: SentinelOpenPathSnapshot?
    ) -> SentinelRecipeFinding? {
        let present = recipe.paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !present.isEmpty else { return nil }
        let folders = present.compactMap { path in
            size(path).map { SentinelRecipeFinding.Folder(path: path, bytes: $0) }
        }.sorted { $0.bytes > $1.bytes }
        let bytes = folders.reduce(0) { $0 + $1.bytes }
        let isOver = bytes / 1_048_576 >= recipe.aboveSizeMB

        let busyWith = isOver ? busyWith(recipe, present: present, running: running, open: open) : []
        let state: SentinelRecipeState = isOver
            ? (busyWith.isEmpty ? .overLimit : .busy)
            // Folders without a size could push it over the limit.
            : (folders.count < present.count ? .unmeasured : .underLimit)
        return SentinelRecipeFinding(recipe: recipe, state: state, bytes: bytes, folders: folders, busyWith: busyWith)
    }
}
