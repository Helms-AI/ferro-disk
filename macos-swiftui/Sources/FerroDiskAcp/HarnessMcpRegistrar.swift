import Foundation

// MARK: - Universal Harness MCP Config Formats & Types

public enum HarnessMcpConfigFormat: String, Codable, Sendable {
    /// Standard `{"mcpServers": {"<id>": {"command": "...", "args": []}}}`.
    case mcpServersJson
    /// Claude Code `{"mcpServers": {"<id>": {"type": "stdio", "command": "...", "args": [], "env": {}}}}`.
    case claudeJson
    /// OpenAI Codex `[mcp_servers.<id>]` TOML table.
    case codexToml
    /// OpenCode `{"mcp": {"<id>": {"type": "local", "command": ["..."], "enabled": true}}}`.
    case openCodeJson
    /// Zed `{"context_servers": {"<id>": {"command": {"path": "...", "args": []}}}}`.
    case zedJson
}

public struct HarnessMcpTarget: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let detected: Bool
    public let configPath: String
    public let format: HarnessMcpConfigFormat

    public init(
        id: String,
        displayName: String,
        detected: Bool,
        configPath: String,
        format: HarnessMcpConfigFormat
    ) {
        self.id = id
        self.displayName = displayName
        self.detected = detected
        self.configPath = configPath
        self.format = format
    }
}

public struct HarnessMcpRegistrationStatus: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let detected: Bool
    public let configPath: String
    public let registered: Bool
    public let commandMatches: Bool
    public let action: String
    public let error: String?

    public init(
        id: String,
        displayName: String,
        detected: Bool,
        configPath: String,
        registered: Bool,
        commandMatches: Bool,
        action: String,
        error: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.detected = detected
        self.configPath = configPath
        self.registered = registered
        self.commandMatches = commandMatches
        self.action = action
        self.error = error
    }
}

public struct HarnessMcpSyncReport: Codable, Sendable, Equatable {
    public let serverName: String
    public let installedBinaryPath: String
    public let registeredCount: Int
    public let detectedCount: Int
    public let results: [HarnessMcpRegistrationStatus]

    public init(
        serverName: String,
        installedBinaryPath: String,
        registeredCount: Int,
        detectedCount: Int,
        results: [HarnessMcpRegistrationStatus]
    ) {
        self.serverName = serverName
        self.installedBinaryPath = installedBinaryPath
        self.registeredCount = registeredCount
        self.detectedCount = detectedCount
        self.results = results
    }
}

// MARK: - Universal Harness MCP Registrar (`~/.config/harness-detection/` + Direct Fallback)

private struct HarnessDetectionMarker: Decodable {
    let id: String?
    let displayName: String?
    let detected: Bool?
}

public struct HarnessMcpRegistrar: Sendable {
    public static let serverName = "ferrodisk"

    private struct HarnessSpec {
        let id: String
        let displayName: String
        let markerDirRelative: String
        let configRelativePath: String
        let format: HarnessMcpConfigFormat
    }

    private static let supportedSpecs: [HarnessSpec] = [
        HarnessSpec(id: "claude", displayName: "Claude Code", markerDirRelative: ".claude", configRelativePath: ".claude.json", format: .claudeJson),
        HarnessSpec(id: "codex", displayName: "OpenAI Codex", markerDirRelative: ".codex", configRelativePath: ".codex/config.toml", format: .codexToml),
        HarnessSpec(id: "antigravity", displayName: "Google Antigravity", markerDirRelative: ".gemini/antigravity", configRelativePath: ".gemini/antigravity/mcp_config.json", format: .mcpServersJson),
        HarnessSpec(id: "gemini-cli", displayName: "Gemini CLI", markerDirRelative: ".gemini", configRelativePath: ".gemini/settings.json", format: .mcpServersJson),
        HarnessSpec(id: "cursor", displayName: "Cursor", markerDirRelative: ".cursor", configRelativePath: ".cursor/mcp.json", format: .mcpServersJson),
        HarnessSpec(id: "kiro", displayName: "Kiro", markerDirRelative: ".kiro", configRelativePath: ".kiro/settings/mcp.json", format: .mcpServersJson),
        HarnessSpec(id: "copilot", displayName: "GitHub Copilot", markerDirRelative: ".copilot", configRelativePath: ".copilot/mcp-config.json", format: .mcpServersJson),
        HarnessSpec(id: "opencode", displayName: "OpenCode", markerDirRelative: ".config/opencode", configRelativePath: ".config/opencode/opencode.json", format: .openCodeJson),
        HarnessSpec(id: "windsurf", displayName: "Windsurf", markerDirRelative: ".codeium/windsurf", configRelativePath: ".codeium/windsurf/mcp_config.json", format: .mcpServersJson),
        HarnessSpec(id: "zed", displayName: "Zed", markerDirRelative: ".config/zed", configRelativePath: ".config/zed/settings.json", format: .zedJson),
    ]

    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public var canonicalBinaryURL: URL {
        homeDirectory
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("ferrodisk-mcp")
    }

    @discardableResult
    public func installBinary(from sourceBinaryURL: URL, dryRun: Bool = false) throws -> URL {
        let dest = canonicalBinaryURL
        let fm = FileManager.default
        if dryRun {
            return dest
        }
        let srcStd = sourceBinaryURL.standardizedFileURL.path
        let destStd = dest.standardizedFileURL.path
        if srcStd == destStd {
            return dest
        }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tempDest = dest.deletingLastPathComponent().appendingPathComponent(".ferrodisk-mcp.tmp.\(UUID().uuidString)")
        try fm.copyItem(at: sourceBinaryURL, to: tempDest)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempDest.path)
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: tempDest)
        } else {
            try fm.moveItem(at: tempDest, to: dest)
        }
        return dest
    }

    public func discoverTargets() -> [HarnessMcpTarget] {
        let fm = FileManager.default
        let hdDir = homeDirectory
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("harness-detection", isDirectory: true)
            .appendingPathComponent("harnesses", isDirectory: true)

        return Self.supportedSpecs.map { spec in
            let markerURL = hdDir.appendingPathComponent("\(spec.id).json")
            var isDetected = false
            var displayName = spec.displayName
            if let data = try? Data(contentsOf: markerURL),
               let marker = try? JSONDecoder().decode(HarnessDetectionMarker.self, from: data) {
                isDetected = marker.detected ?? false
                if let name = marker.displayName, !name.isEmpty {
                    displayName = name
                }
            } else {
                let fallbackDir = homeDirectory.appendingPathComponent(spec.markerDirRelative)
                let fallbackCfg = homeDirectory.appendingPathComponent(spec.configRelativePath)
                isDetected = fm.fileExists(atPath: fallbackDir.path) || fm.fileExists(atPath: fallbackCfg.path)
            }
            let configPath = homeDirectory.appendingPathComponent(spec.configRelativePath).path
            return HarnessMcpTarget(
                id: spec.id,
                displayName: displayName,
                detected: isDetected,
                configPath: configPath,
                format: spec.format
            )
        }
    }

    public func registerAllDetected(binaryPath: String, dryRun: Bool = false) -> HarnessMcpSyncReport {
        let targets = discoverTargets()
        var results: [HarnessMcpRegistrationStatus] = []
        var registeredCount = 0
        var detectedCount = 0

        for target in targets {
            guard target.detected else {
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: false,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: "skipped_not_detected"
                ))
                continue
            }
            detectedCount += 1
            do {
                let action = try upsertTarget(target, binaryPath: binaryPath, dryRun: dryRun)
                registeredCount += 1
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: true,
                    configPath: target.configPath,
                    registered: true,
                    commandMatches: true,
                    action: action
                ))
            } catch {
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: true,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: "error",
                    error: error.localizedDescription
                ))
            }
        }

        return HarnessMcpSyncReport(
            serverName: Self.serverName,
            installedBinaryPath: binaryPath,
            registeredCount: registeredCount,
            detectedCount: detectedCount,
            results: results
        )
    }

    public func unregisterAll(dryRun: Bool = false) -> HarnessMcpSyncReport {
        let targets = discoverTargets()
        var results: [HarnessMcpRegistrationStatus] = []
        var detectedCount = 0

        for target in targets {
            if target.detected { detectedCount += 1 }
            let url = URL(fileURLWithPath: target.configPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: target.detected,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: "absent"
                ))
                continue
            }
            do {
                let removed = try removeFromTarget(target, dryRun: dryRun)
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: target.detected,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: removed ? (dryRun ? "would_remove" : "removed") : "not_present"
                ))
            } catch {
                results.append(HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: target.detected,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: "error",
                    error: error.localizedDescription
                ))
            }
        }

        return HarnessMcpSyncReport(
            serverName: Self.serverName,
            installedBinaryPath: canonicalBinaryURL.path,
            registeredCount: 0,
            detectedCount: detectedCount,
            results: results
        )
    }

    public func status(expectedBinaryPath: String? = nil) -> HarnessMcpSyncReport {
        let expected = expectedBinaryPath ?? canonicalBinaryURL.path
        let targets = discoverTargets()
        var results: [HarnessMcpRegistrationStatus] = []
        var detectedCount = 0
        var registeredCount = 0

        for target in targets {
            if target.detected { detectedCount += 1 }
            let inspected = inspectTarget(target, expectedBinaryPath: expected)
            if inspected.registered { registeredCount += 1 }
            results.append(inspected)
        }

        return HarnessMcpSyncReport(
            serverName: Self.serverName,
            installedBinaryPath: expected,
            registeredCount: registeredCount,
            detectedCount: detectedCount,
            results: results
        )
    }

    // MARK: - JSON & TOML Read/Write Helpers

    private enum RegistrarError: LocalizedError {
        case invalidJsonObject(String)

        var errorDescription: String? {
            switch self {
            case .invalidJsonObject(let path):
                return "Refusing to overwrite invalid JSON config: \(URL(fileURLWithPath: path).lastPathComponent)"
            }
        }
    }

    private func loadJsonObject(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let data = try Data(contentsOf: url)
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return [:]
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data),
              let dict = parsed as? [String: Any] else {
            throw RegistrarError.invalidJsonObject(url.path)
        }
        return dict
    }

    private func writeJsonObject(_ dict: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
    }

    private func jsonSectionKey(for format: HarnessMcpConfigFormat) -> String {
        switch format {
        case .openCodeJson: return "mcp"
        case .zedJson: return "context_servers"
        case .mcpServersJson, .claudeJson: return "mcpServers"
        case .codexToml: return "mcp_servers"
        }
    }

    private func makeJsonEntry(for format: HarnessMcpConfigFormat, binaryPath: String) -> [String: Any] {
        switch format {
        case .claudeJson:
            return [
                "type": "stdio",
                "command": binaryPath,
                "args": [String](),
                "env": [String: String](),
            ]
        case .openCodeJson:
            return [
                "type": "local",
                "command": [binaryPath],
                "enabled": true,
            ]
        case .zedJson:
            return [
                "command": [
                    "path": binaryPath,
                    "args": [String](),
                ],
            ]
        case .mcpServersJson, .codexToml:
            return [
                "command": binaryPath,
                "args": [String](),
            ]
        }
    }

    private func extractCommand(from entry: Any?, format: HarnessMcpConfigFormat) -> String? {
        guard let dict = entry as? [String: Any] else { return nil }
        switch format {
        case .openCodeJson:
            if let arr = dict["command"] as? [String] { return arr.first }
            return dict["command"] as? String
        case .zedJson:
            if let cmd = dict["command"] as? [String: Any] { return cmd["path"] as? String }
            return dict["command"] as? String
        case .mcpServersJson, .claudeJson, .codexToml:
            return dict["command"] as? String
        }
    }

    private func upsertTarget(_ target: HarnessMcpTarget, binaryPath: String, dryRun: Bool) throws -> String {
        let url = URL(fileURLWithPath: target.configPath)
        if target.format == .codexToml {
            let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let updated = Self.upsertCodexToml(existing, serverName: Self.serverName, binaryPath: binaryPath)
            if updated == existing {
                return "unchanged"
            }
            if !dryRun {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(updated.utf8).write(to: url, options: .atomic)
            }
            return dryRun ? "would_update" : "registered"
        }

        var root = try loadJsonObject(at: url)
        let sectionKey = jsonSectionKey(for: target.format)
        var section = (root[sectionKey] as? [String: Any]) ?? [:]
        let newEntry = makeJsonEntry(for: target.format, binaryPath: binaryPath)
        let oldCmd = extractCommand(from: section[Self.serverName], format: target.format)
        let alreadyExact = oldCmd == binaryPath && section[Self.serverName] != nil
        if alreadyExact {
            return "unchanged"
        }
        section[Self.serverName] = newEntry
        root[sectionKey] = section
        if !dryRun {
            try writeJsonObject(root, to: url)
        }
        return dryRun ? "would_update" : "registered"
    }

    private func removeFromTarget(_ target: HarnessMcpTarget, dryRun: Bool) throws -> Bool {
        let url = URL(fileURLWithPath: target.configPath)
        if target.format == .codexToml {
            let existing = try String(contentsOf: url, encoding: .utf8)
            let (updated, removed) = Self.removeCodexTomlSection(existing, serverName: Self.serverName)
            if removed && !dryRun {
                try Data(updated.utf8).write(to: url, options: .atomic)
            }
            return removed
        }

        var root = try loadJsonObject(at: url)
        let sectionKey = jsonSectionKey(for: target.format)
        guard var section = root[sectionKey] as? [String: Any], section[Self.serverName] != nil else {
            return false
        }
        section.removeValue(forKey: Self.serverName)
        root[sectionKey] = section
        if !dryRun {
            try writeJsonObject(root, to: url)
        }
        return true
    }

    private func inspectTarget(_ target: HarnessMcpTarget, expectedBinaryPath: String) -> HarnessMcpRegistrationStatus {
        let url = URL(fileURLWithPath: target.configPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return HarnessMcpRegistrationStatus(
                id: target.id,
                displayName: target.displayName,
                detected: target.detected,
                configPath: target.configPath,
                registered: false,
                commandMatches: false,
                action: "absent"
            )
        }
        if target.format == .codexToml {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                return HarnessMcpRegistrationStatus(
                    id: target.id,
                    displayName: target.displayName,
                    detected: target.detected,
                    configPath: target.configPath,
                    registered: false,
                    commandMatches: false,
                    action: "unreadable"
                )
            }
            let cmd = Self.extractCodexCommand(text, serverName: Self.serverName)
            return HarnessMcpRegistrationStatus(
                id: target.id,
                displayName: target.displayName,
                detected: target.detected,
                configPath: target.configPath,
                registered: cmd != nil,
                commandMatches: cmd == expectedBinaryPath,
                action: cmd != nil ? "registered" : "not_registered"
            )
        }
        do {
            let root = try loadJsonObject(at: url)
            let sectionKey = jsonSectionKey(for: target.format)
            let section = root[sectionKey] as? [String: Any]
            let cmd = extractCommand(from: section?[Self.serverName], format: target.format)
            return HarnessMcpRegistrationStatus(
                id: target.id,
                displayName: target.displayName,
                detected: target.detected,
                configPath: target.configPath,
                registered: cmd != nil,
                commandMatches: cmd == expectedBinaryPath,
                action: cmd != nil ? "registered" : "not_registered"
            )
        } catch {
            return HarnessMcpRegistrationStatus(
                id: target.id,
                displayName: target.displayName,
                detected: target.detected,
                configPath: target.configPath,
                registered: false,
                commandMatches: false,
                action: "error",
                error: error.localizedDescription
            )
        }
    }

    // MARK: - Lossless Codex TOML Section Surgery

    private static func isTargetCodexHeader(_ trimmedLine: String, serverName: String) -> Bool {
        trimmedLine == "[mcp_servers.\(serverName)]"
            || trimmedLine.hasPrefix("[mcp_servers.\(serverName).")
    }

    private static func tomlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func removeCodexTomlSection(_ text: String, serverName: String) -> (String, Bool) {
        let lines = text.components(separatedBy: "\n")
        var output: [String] = []
        var skipping = false
        var removed = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                if isTargetCodexHeader(trimmed, serverName: serverName) {
                    skipping = true
                    removed = true
                    continue
                } else {
                    skipping = false
                }
            }
            if !skipping {
                output.append(line)
            }
        }

        while output.last?.trimmingCharacters(in: .whitespaces).isEmpty == true && output.count > 1 {
            output.removeLast()
        }
        let result = output.joined(separator: "\n")
        return (result.hasSuffix("\n") || result.isEmpty ? result : result + "\n", removed)
    }

    private static func upsertCodexToml(_ text: String, serverName: String, binaryPath: String) -> String {
        let (stripped, _) = removeCodexTomlSection(text, serverName: serverName)
        let block = """
        [mcp_servers.\(serverName)]
        command = "\(tomlEscape(binaryPath))"
        args = []
        """
        let body = stripped.trimmingCharacters(in: .newlines)
        if body.isEmpty {
            return block + "\n"
        }
        return body + "\n\n" + block + "\n"
    }

    private static func extractCodexCommand(_ text: String, serverName: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        var inTarget = false
        let exactHeader = "[mcp_servers.\(serverName)]"
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                inTarget = (trimmed == exactHeader)
                continue
            }
            guard inTarget, trimmed.hasPrefix("command") else { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let rawVal = parts[1].trimmingCharacters(in: .whitespaces)
            if rawVal.hasPrefix("\"") && rawVal.hasSuffix("\"") && rawVal.count >= 2 {
                let inner = String(rawVal.dropFirst().dropLast())
                return inner
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
        }
        return nil
    }
}
