import Foundation

// MARK: - 3-Layer Profile Discovery & Configuration Persistence

public struct SentinelRejectedProfileFile: Codable, Sendable, Equatable {
    public let filePath: String
    public let origin: SentinelProfileOrigin
    public let reason: String

    public init(filePath: String, origin: SentinelProfileOrigin, reason: String) {
        self.filePath = filePath
        self.origin = origin
        self.reason = reason
    }
}

public struct SentinelProfileLoadResult: Sendable, Equatable {
    public let profiles: [SentinelJobProfile]
    public let rejectedFiles: [SentinelRejectedProfileFile]

    public init(profiles: [SentinelJobProfile], rejectedFiles: [SentinelRejectedProfileFile]) {
        self.profiles = profiles
        self.rejectedFiles = rejectedFiles
    }
}

public struct SentinelProfileStore: Sendable {
    public let bundledDirectory: URL?
    public let userDirectory: URL
    public let pluginDirectory: URL
    public let configURL: URL
    public let homeDirectory: String

    public init(
        bundledDirectory: URL? = SentinelProfileStore.resolveBundledProfilesDirectory(),
        userDirectory: URL? = nil,
        pluginDirectory: URL? = nil,
        configURL: URL? = nil,
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.homeDirectory = homeDirectory
        self.bundledDirectory = bundledDirectory
        let sentinelConfigRoot = URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent(".config/ferrodisk/sentinel", isDirectory: true)
        self.userDirectory = userDirectory ?? sentinelConfigRoot.appendingPathComponent("profiles", isDirectory: true)
        self.pluginDirectory = pluginDirectory ?? sentinelConfigRoot.appendingPathComponent("plugins.d", isDirectory: true)

        if let configURL {
            self.configURL = configURL
        } else {
            self.configURL = Self.defaultAppSupportDirectory(homeDirectory: homeDirectory)
                .appendingPathComponent("sentinel-config.json")
        }
    }

    public static func defaultAppSupportDirectory(homeDirectory: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent("Library/Application Support/FerroDisk", isDirectory: true)
    }

    public static func resolveBundledProfilesDirectory() -> URL? {
        bundledFolder("sentinel-profiles", override: "FERRODISK_SENTINEL_PROFILES_DIR")
    }

    /// Finds a folder that ships with the app, or in the repository during development.
    public static func bundledFolder(_ name: String, override variable: String) -> URL? {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment[variable], !envDir.isEmpty, fm.fileExists(atPath: envDir) {
            return URL(fileURLWithPath: envDir, isDirectory: true)
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent(name, isDirectory: true),
           fm.fileExists(atPath: bundled.path) {
            return bundled
        }
        var seeds: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath)]
        // The MCP server is also installed outside the app.
        if let exe = Bundle.main.executableURL { seeds.append(exe.deletingLastPathComponent()) }
        for seed in seeds {
            var cur = seed.standardizedFileURL
            for _ in 0..<8 {
                let candidate = cur.appendingPathComponent(name, isDirectory: true)
                if fm.fileExists(atPath: candidate.path) { return candidate }
                let parent = cur.deletingLastPathComponent()
                if parent.path == cur.path { break }
                cur = parent
            }
        }
        let installed = URL(fileURLWithPath: "/Applications/FerroDisk.app/Contents/Resources/\(name)", isDirectory: true)
        return fm.fileExists(atPath: installed.path) ? installed : nil
    }

    // MARK: - Config Persistence (Off by Default, Observe & Alert Default Mode)

    public func loadConfig() -> SentinelConfig {
        (try? readConfig()) ?? .default
    }

    public func readConfig() throws -> SentinelConfig {
        let data: Data
        do { data = try Data(contentsOf: configURL) }
        catch CocoaError.fileReadNoSuchFile { return .default }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SentinelConfig.self, from: data)
    }

    public func saveConfig(_ config: SentinelConfig) throws {
        var updated = config
        updated.updatedAt = Date()
        try FileManager.default.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(updated)
        try data.write(to: configURL, options: .atomic)
    }

    // MARK: - 3-Layer Discovery

    public func loadAll() -> SentinelProfileLoadResult {
        var byId: [String: SentinelJobProfile] = [:]
        var rejected: [SentinelRejectedProfileFile] = []

        // Layer 1: Bundled starter templates (read-only)
        if let bundledDirectory {
            let (loaded, errs) = loadDirectory(bundledDirectory, defaultOrigin: .bundled)
            for p in loaded { byId[p.id] = p }
            rejected.append(contentsOf: errs)
        }

        // Layer 3: Drop-in plugins (cannot override user profiles; strictly validated)
        let (plugins, pluginErrs) = loadDirectory(pluginDirectory, defaultOrigin: .plugin)
        for var p in plugins {
            p.origin = .plugin
            byId[p.id] = p
        }
        rejected.append(contentsOf: pluginErrs)

        // Layer 2: User profiles (highest precedence)
        let (userProfiles, userErrs) = loadDirectory(userDirectory, defaultOrigin: .user)
        for p in userProfiles {
            byId[p.id] = p
        }
        rejected.append(contentsOf: userErrs)

        let sorted = byId.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.id < rhs.id
        }
        return SentinelProfileLoadResult(profiles: sorted, rejectedFiles: rejected)
    }

    public func saveUserProfile(_ profile: SentinelJobProfile) throws -> URL {
        var normalized = profile
        if normalized.origin == .bundled {
            normalized.origin = .user
        }
        let toml = try SentinelTomlCodec.encode(normalized, homeDirectory: homeDirectory)
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let targetURL = userDirectory.appendingPathComponent("\(normalized.id).toml")
        try toml.write(to: targetURL, atomically: true, encoding: .utf8)
        return targetURL
    }

    public func deleteUserProfile(id: String) throws -> Bool {
        let targetURL = userDirectory.appendingPathComponent("\(id).toml")
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            return false
        }
        try FileManager.default.removeItem(at: targetURL)
        return true
    }

    private func loadDirectory(
        _ directory: URL,
        defaultOrigin: SentinelProfileOrigin
    ) -> ([SentinelJobProfile], [SentinelRejectedProfileFile]) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return ([], [])
        }
        let tomlFiles = entries
            .filter { $0.pathExtension.lowercased() == "toml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var profiles: [SentinelJobProfile] = []
        var rejected: [SentinelRejectedProfileFile] = []
        for url in tomlFiles {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let parsed = try SentinelTomlCodec.decode(
                    text,
                    defaultOrigin: defaultOrigin,
                    homeDirectory: homeDirectory
                )
                profiles.append(parsed)
            } catch {
                rejected.append(SentinelRejectedProfileFile(
                    filePath: url.path,
                    origin: defaultOrigin,
                    reason: error.localizedDescription
                ))
            }
        }
        return (profiles, rejected)
    }
}
