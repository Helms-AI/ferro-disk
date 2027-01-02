import CryptoKit
import FerroDiskIdentity
import FerroDiskScanner
import Foundation

public enum SentinelRecipeArea: String, Codable, Sendable, CaseIterable {
    case languages, tools, ai, system
}

public enum SentinelRecipeTreatment: String, Codable, Sendable, CaseIterable {
    /// Sentinel may clean this by itself once the user turns that on.
    case clean
    /// Only the user can decide.
    case ask
    /// The user wants to keep it, so Sentinel never mentions it.
    case keep
}

/// What to do about one known thing that fills the disk.
public struct SentinelRecipe: Identifiable, Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let id: String
    public let name: String
    public let area: SentinelRecipeArea
    public let treatment: SentinelRecipeTreatment
    public let aboveSizeMB: Int64
    /// What the user loses, in one sentence.
    public let note: String
    /// Folders to measure, without `~`.
    public let paths: [String]
    /// Programs that must not be running, including those its rules name.
    public let busy: [String]
    /// The tool's own cleaner, used in place of deleting the folders.
    public let cleaner: SentinelToolAdapter?
    /// Facts that must still be true of its folders each time it cleans.
    public let proof: Set<SentinelUnknownFolder.Evidence>

    public init(
        id: String, name: String, area: SentinelRecipeArea, treatment: SentinelRecipeTreatment, aboveSizeMB: Int64,
        note: String, paths: [String], busy: [String], cleaner: SentinelToolAdapter?,
        proof: Set<SentinelUnknownFolder.Evidence> = []
    ) {
        self.id = id
        self.name = name
        self.area = area
        self.treatment = treatment
        self.aboveSizeMB = aboveSizeMB
        self.note = note
        self.paths = paths
        self.busy = busy
        self.cleaner = cleaner
        self.proof = proof
    }
}

public enum SentinelRecipeError: Error, Equatable, Sendable, LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self { case .invalid(let reason): return reason }
    }
}

public struct SentinelRecipeLoadResult: Sendable, Equatable {
    public let recipes: [SentinelRecipe]
    public let rejected: [SentinelRejectedProfileFile]
}

/// Loads the recipes that ship with FerroDisk, then the user's own. A user
/// recipe with the same ID replaces the bundled one.
public struct SentinelRecipeStore: Sendable {
    private let bundledDirectory: URL?
    private let rulesDirectory: URL?
    private let userDirectory: URL
    private let homeDirectory: String

    public init(
        bundledDirectory: URL? = SentinelProfileStore.bundledFolder(
            "sentinel-recipes", override: "FERRODISK_SENTINEL_RECIPES_DIR"),
        rulesDirectory: URL? = SentinelProfileStore.bundledFolder(
            "rules/filesystem/macos", override: "FERRODISK_RULES_DIR"),
        userDirectory: URL? = nil, homeDirectory: String = NSHomeDirectory()
    ) {
        self.bundledDirectory = bundledDirectory
        self.rulesDirectory = rulesDirectory
        self.userDirectory = userDirectory ?? AppFolders.current.settings(home: homeDirectory)
            .appendingPathComponent("sentinel/recipes", isDirectory: true)
        self.homeDirectory = homeDirectory
    }

    /// Saves what the user decided about a folder as a recipe of their own.
    public func remember(
        _ path: String, as treatment: SentinelRecipeTreatment, aboveGigabytes: Int64, note: String
    ) throws -> SentinelRecipe {
        let folder = try ordinaryFolder(path)
        guard FileManager.default.fileExists(atPath: folder) else {
            throw SentinelRecipeError.invalid("There is no folder \(folder).")
        }
        let digest = SHA256.hash(data: Data(folder.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        let id = "my-\(digest)"
        let others = load().recipes.filter { $0.id != id }
        if let other = others.first(where: { $0.paths.contains { Self.overlap($0, folder) } }) {
            throw SentinelRecipeError.invalid("The recipe \(other.id) already covers this folder.")
        }
        var lines = [
            "schema_version = 1", "id = \"\(id)\"",
            "name = \(try Self.quoted(URL(fileURLWithPath: folder).lastPathComponent))",
            "area = \"system\"", "treatment = \"\(treatment.rawValue)\"",
            "above_size_mb = \(max(1, min(aboveGigabytes, 100_000)) * 1_024)",
            "paths = [\(try Self.quoted(folder))]", "note = \(try Self.quoted(note))",
        ]
        if treatment == .clean {
            let proof = SentinelUnknownFolder.cacheEvidence(of: folder, homeDirectory: homeDirectory)
            guard !proof.isEmpty else {
                throw SentinelRecipeError.invalid("Nothing on this Mac proves that \(folder) is a cache, so it can't be cleaned.")
            }
            lines.append("proof = [\(proof.map { "\"\($0.rawValue)\"" }.sorted().joined(separator: ", "))]")
            lines.append("busy = [\(DarwinProcessProbe.guardedBuildNames.sorted().map { "\"\($0)\"" }.joined(separator: ", "))]")
        }
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let file = userDirectory.appendingPathComponent("\(id).toml")
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        return try read(file, rules: [:])
    }

    public func load() -> SentinelRecipeLoadResult {
        let rules = ruleFiles()
        var byId: [String: SentinelRecipe] = [:]
        var rejected: [SentinelRejectedProfileFile] = []
        for (directory, origin) in [(bundledDirectory, SentinelProfileOrigin.bundled), (userDirectory, .user)] {
            for file in directory.map(Self.tomlFiles) ?? [] {
                do {
                    let recipe = try read(file, rules: rules)
                    byId[recipe.id] = recipe
                } catch {
                    rejected.append(SentinelRejectedProfileFile(
                        filePath: file.path, origin: origin, reason: error.localizedDescription))
                }
            }
        }
        return SentinelRecipeLoadResult(recipes: byId.values.sorted { $0.id < $1.id }, rejected: rejected)
    }

    private static func overlap(_ first: String, _ second: String) -> Bool {
        first == second || first.hasPrefix(second + "/") || second.hasPrefix(first + "/")
    }

    private static func quoted(_ text: String) throws -> String {
        guard !text.isEmpty, text.count <= 1_000,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.newlines).contains($0) }) else {
            throw SentinelRecipeError.invalid("Use one line of plain text.")
        }
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func tomlFiles(in directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "toml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func ruleFiles() -> [String: URL] {
        guard let rulesDirectory,
              let walk = FileManager.default.enumerator(at: rulesDirectory, includingPropertiesForKeys: nil)
        else { return [:] }
        let files = walk.compactMap { $0 as? URL }.filter { $0.pathExtension == "toml" }
        return Dictionary(
            files.map { ($0.deletingPathExtension().lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Reading

    private static let keys: Set<String> = [
        "schema_version", "id", "name", "area", "treatment", "above_size_mb", "note", "rules", "paths", "busy", "cleaner",
        "proof",
    ]

    private func read(_ file: URL, rules: [String: URL]) throws -> SentinelRecipe {
        let document = try TomlDocument(String(contentsOf: file, encoding: .utf8))
        guard document.tables.count == 1, let table = document.tables.first else {
            throw SentinelRecipeError.invalid("A recipe has no [sections].")
        }
        if let unknown = table.values.keys.sorted().first(where: { !Self.keys.contains($0) }) {
            throw SentinelRecipeError.invalid("Unknown key \(unknown).")
        }
        func text(_ key: String) throws -> String {
            guard case .text(let text)? = table.values[key], !text.isEmpty else {
                throw SentinelRecipeError.invalid("\(key) must be text.")
            }
            return text
        }
        func number(_ key: String) throws -> Int64 {
            guard case .number(let number)? = table.values[key], number > 0 else {
                throw SentinelRecipeError.invalid("\(key) must be a whole number above zero.")
            }
            return number
        }
        func list(_ key: String) throws -> [String] {
            guard let value = table.values[key] else { return [] }
            guard case .texts(let list) = value, !list.contains("") else {
                throw SentinelRecipeError.invalid("\(key) must be a list of text.")
            }
            return list
        }
        func choice<Value: RawRepresentable & CaseIterable>(_ key: String) throws -> Value where Value.RawValue == String {
            guard let value = Value(rawValue: try text(key)) else {
                let options = Value.allCases.map(\.rawValue).joined(separator: ", ")
                throw SentinelRecipeError.invalid("\(key) must be one of: \(options).")
            }
            return value
        }

        guard try number("schema_version") == SentinelRecipe.currentSchemaVersion else {
            throw SentinelRecipeError.invalid("This recipe needs a newer version of FerroDisk.")
        }
        let id = try text("id")
        guard id.range(of: "^[a-z0-9][a-z0-9-]{0,63}$", options: .regularExpression) != nil else {
            throw SentinelRecipeError.invalid("id may use lowercase letters, digits and hyphens.")
        }
        let treatment: SentinelRecipeTreatment = try choice("treatment")
        let cleaner: SentinelToolAdapter? = table.values["cleaner"] == nil ? nil : try choice("cleaner")
        let ruleIds = try list("rules"), ownPaths = try list("paths").map(ordinaryFolder)
        let proof = try Set(list("proof").map { name in
            guard let evidence = SentinelUnknownFolder.Evidence(rawValue: name),
                  SentinelUnknownFolder.cacheProofs.contains(evidence) else {
                let options = SentinelUnknownFolder.cacheProofs.map(\.rawValue).sorted().joined(separator: ", ")
                throw SentinelRecipeError.invalid("proof may list: \(options).")
            }
            return evidence
        })
        guard proof.isEmpty || (ruleIds.isEmpty && cleaner == nil) else {
            throw SentinelRecipeError.invalid("proof is only for your own paths.")
        }
        let covered = try ruleIds.map { id in
            guard let file = rules[id] else { throw SentinelRecipeError.invalid("There is no cleanup rule \(id).") }
            return try readRule(file)
        }
        let paths = covered.flatMap(\.paths) + ownPaths
        let busy = Set(try list("busy") + covered.flatMap(\.busy)).sorted()
        guard !paths.isEmpty else { throw SentinelRecipeError.invalid("Name at least one rule or path.") }
        if treatment == .clean {
            guard ownPaths.isEmpty || cleaner != nil || !proof.isEmpty else {
                throw SentinelRecipeError.invalid(
                    "Only folders from a verified rule can be cleaned. Use treatment = \"ask\" for your own paths.")
            }
            guard !busy.isEmpty else {
                throw SentinelRecipeError.invalid("List the programs that must not be running in busy.")
            }
        }
        return SentinelRecipe(
            id: id, name: try text("name"), area: try choice("area"), treatment: treatment,
            aboveSizeMB: try number("above_size_mb"), note: try text("note"), paths: paths, busy: busy, cleaner: cleaner,
            proof: proof)
    }

    private func ordinaryFolder(_ raw: String) throws -> String {
        let expanded = SentinelTomlCodec.expandPathPrefix(raw, homeDirectory: homeDirectory)
        let parts = expanded.split(separator: "/")
        guard expanded.hasPrefix("/"), parts.count >= 2, !parts.contains(".."), !parts.contains("."),
              !expanded.contains(where: { "*?[]{}".contains($0) }) else {
            throw SentinelRecipeError.invalid("\(raw) must be one exact folder, starting with ~/ or /.")
        }
        let path = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let home = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        guard path != home, !home.hasPrefix(path + "/"), !FerroSafetyPolicy.isSystemPath(path) else {
            throw SentinelRecipeError.invalid("\(raw) is a protected folder.")
        }
        return path
    }

    /// Accepts only a rule that covers whole, exactly named folders. Anything
    /// narrower would make the size, and later the cleanup, wrong.
    private func readRule(_ file: URL) throws -> (paths: [String], busy: [String]) {
        let id = file.deletingPathExtension().lastPathComponent
        let document = try TomlDocument(String(contentsOf: file, encoding: .utf8))
        guard document.tables(named: "verification").first?.values["lifecycle"] == .text("verified") else {
            throw SentinelRecipeError.invalid("Rule \(id) is not verified.")
        }
        guard document.tables(named: "matcher").first?.values["kind"] == .text("all") else {
            throw SentinelRecipeError.invalid("Rule \(id) covers only some of the files in its folders.")
        }
        let variables = [
            "${home}/": "~/", "${user_library}/": "~/Library/",
            "${application_support}/": "~/Library/Application Support/",
        ]
        let paths = try document.tables(named: "roots").map { root in
            guard Set(root.values.keys).isSubset(of: ["template", "verified_rebuildable"]),
                  case .text(let template)? = root.values["template"],
                  let (variable, prefix) = variables.first(where: { template.hasPrefix($0.key) }) else {
                throw SentinelRecipeError.invalid("Rule \(id) does not name its folders exactly.")
            }
            return try ordinaryFolder(prefix + template.dropFirst(variable.count))
        }
        guard case .texts(let busy)? = document.tables.first?.values["required_stopped_processes"] else {
            throw SentinelRecipeError.invalid("Rule \(id) does not say which programs must be closed.")
        }
        return (paths, busy)
    }
}
