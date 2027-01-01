import FerroDiskAcp
import FerroDiskScanner
import Foundation

// MARK: - Event Log Reader (Actions & Dead-Letter Feed)

public enum SentinelEventFilterCategory: String, CaseIterable, Sendable, Hashable {
    case all
    case actionsAndDryRuns = "actions_and_dry_runs"
    case deadLetters = "dead_letters"

    public var displayLabel: String {
        switch self {
        case .all: return "All Events"
        case .actionsAndDryRuns: return "Actions & Dry-Runs"
        case .deadLetters: return "Skipped / Blocked"
        }
    }
}

public enum SentinelEventLogStore {
    public static func defaultEventsLogURL(homeDirectory: String = NSHomeDirectory()) -> URL {
        SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory)
            .appendingPathComponent("sentinel-events.jsonl")
    }

    /// Reads recent `SentinelEventRecord` entries newest-first, tolerating corrupt or partial JSONL lines.
    public static func readRecentEvents(
        from url: URL = SentinelEventLogStore.defaultEventsLogURL(),
        limit: Int = 200
    ) -> [SentinelEventRecord] {
        (try? loadRecentEvents(from: url, limit: limit)) ?? []
    }

    /// Reads the append-only log backwards, carrying a split record across chunk boundaries.
    /// A missing log is a clean first launch. Report I/O errors separately from an empty log.
    public static func loadRecentEvents(
        from url: URL = SentinelEventLogStore.defaultEventsLogURL(),
        limit: Int = 200
    ) throws -> [SentinelEventRecord] {
        guard limit > 0 else { return [] }
        let file: FileHandle
        do { file = try FileHandle(forReadingFrom: url) }
        catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return [] }
        defer { try? file.close() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var offset = try file.seekToEnd()
        var remaining = 2 * 1024 * 1024
        var suffix = Data()
        var hasRecords = false
        var parsed: [SentinelEventRecord] = []
        while offset > 0, remaining > 0, parsed.count < limit {
            try Task.checkCancellation()
            let size = Int(min(offset, UInt64(min(64 * 1024, remaining))))
            remaining -= size
            offset -= UInt64(size)
            try file.seek(toOffset: offset)
            guard var chunk = try file.read(upToCount: size), chunk.count == size else {
                throw CocoaError(.fileReadUnknown)
            }
            chunk.append(suffix)
            let lines = chunk.split(separator: 10, omittingEmptySubsequences: false)
            suffix = offset > 0 ? Data(lines[0]) : Data()
            for line in lines.dropFirst(offset > 0 ? 1 : 0).reversed() where !line.isEmpty {
                hasRecords = true
                if let record = try? decoder.decode(SentinelEventRecord.self, from: line) {
                    parsed.append(record)
                    if parsed.count == limit { break }
                }
            }
        }
        if parsed.isEmpty && (offset > 0 || hasRecords) { throw CocoaError(.fileReadCorruptFile) }
        return parsed.sorted { $0.timestamp > $1.timestamp }
    }

    public static func filterEvents(
        _ events: [SentinelEventRecord],
        category: SentinelEventFilterCategory
    ) -> [SentinelEventRecord] {
        switch category {
        case .all:
            return events
        case .actionsAndDryRuns:
            return events.filter { $0.kind == "action" || $0.kind == "dry_run" || $0.kind == "observe" }
        case .deadLetters:
            return events.filter { $0.kind == "dead_letter" }
        }
    }
}

// MARK: - Human-Readable Config UI Label Formatter

public enum SentinelConfigFieldFormatter {
    public static func displayLabel(forRawValue raw: String, keyPath: String) -> String {
        if raw.isEmpty {
            return "None"
        }
        if keyPath == "mode" {
            if let m = SentinelOperatingMode(rawValue: raw) { return m.displayLabel }
            if let g = SentinelGlobalMode(rawValue: raw) { return g.displayLabel }
        }
        if keyPath == "category", let c = SentinelCategory(rawValue: raw) {
            return c.displayLabel
        }
        if keyPath == "action.kind", let k = SentinelActionKind(rawValue: raw) {
            return k.displayLabel
        }
        if keyPath == "action.adapter", let a = SentinelToolAdapter(rawValue: raw) {
            return a.displayLabel
        }
        if keyPath.hasSuffix(".kind"), let tk = SentinelTriggerKind(rawValue: raw) {
            return tk.displayLabel
        }
        // Fallback across all known enums before humanizing underscores/hyphens.
        if let m = SentinelOperatingMode(rawValue: raw) { return m.displayLabel }
        if let a = SentinelToolAdapter(rawValue: raw) { return a.displayLabel }
        if let k = SentinelActionKind(rawValue: raw) { return k.displayLabel }
        if let c = SentinelCategory(rawValue: raw) { return c.displayLabel }
        if let tk = SentinelTriggerKind(rawValue: raw) { return tk.displayLabel }

        return raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }

    public static func defaultOptions(for field: SentinelConfigField) -> [String] {
        if let explicit = field.options, !explicit.isEmpty {
            return explicit
        }
        switch field.keyPath {
        case "mode":
            return [
                SentinelOperatingMode.observeOnly.rawValue,
                SentinelOperatingMode.autoTrash.rawValue,
                SentinelOperatingMode.guardedReclaim.rawValue,
            ]
        case "category":
            return SentinelCategory.allCases.map(\.rawValue)
        case "action.kind":
            return SentinelActionKind.allCases.map(\.rawValue)
        case "action.adapter":
            return [""] + SentinelToolAdapter.allCases.map(\.rawValue)
        default:
            if field.keyPath.hasSuffix(".kind") {
                return SentinelTriggerKind.allCases.map(\.rawValue)
            }
            return []
        }
    }

    public static func formatMegabytes(_ mb: Int64) -> String {
        let clamped = max(0, mb)
        if clamped >= 1024 {
            let gb = Double(clamped) / 1024.0
            if abs(gb - gb.rounded()) < 0.05 {
                return "\(Int(gb.rounded())) GiB"
            }
            return String(format: "%.1f GiB", gb)
        }
        return "\(clamped) MiB"
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        MangoByteFormat.format(max(0, bytes))
    }
}

// MARK: - Two-Way Generative UI Draft Editor Session (Form <-> TOML + Live Dry-Run)

public struct SentinelDraftEditorSession: Sendable, Equatable {
    public var profile: SentinelJobProfile
    public var tomlText: String
    public var changedKeyPaths: Set<String>
    public var rationale: String
    public var providerUsed: String
    public var warnings: [String]
    public let homeDirectory: String

    public init(
        profile: SentinelJobProfile,
        rationale: String = "",
        changedKeyPaths: [String] = [],
        providerUsed: String = "manual",
        warnings: [String] = [],
        homeDirectory: String = NSHomeDirectory()
    ) throws {
        var normalized = profile
        if normalized.configUi.isEmpty {
            normalized.configUi = SentinelGenUiProfileBuilder.defaultConfigUi(for: normalized)
        }
        let encoded = try SentinelTomlCodec.encode(normalized, homeDirectory: homeDirectory)
        self.profile = normalized
        self.tomlText = encoded
        self.changedKeyPaths = Set(changedKeyPaths)
        self.rationale = rationale
        self.providerUsed = providerUsed
        self.warnings = warnings
        self.homeDirectory = homeDirectory
    }

    public mutating func applyFieldValue(_ value: SentinelGenUiValue, at keyPath: String) throws {
        var updated = profile
        try SentinelProfileKeyPathBinder.applyValue(
            value,
            at: keyPath,
            to: &updated,
            homeDirectory: homeDirectory
        )
        let encoded = try SentinelTomlCodec.encode(updated, homeDirectory: homeDirectory)
        profile = updated
        tomlText = encoded
        changedKeyPaths.insert(keyPath)
    }

    public mutating func applyMetadata(id: String? = nil, name: String? = nil, description: String? = nil) throws {
        var updated = profile
        if let id { updated.id = id.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let name { updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let description {
            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.description = trimmed.isEmpty ? nil : trimmed
        }
        let encoded = try SentinelTomlCodec.encode(updated, homeDirectory: homeDirectory)
        profile = updated
        tomlText = encoded
    }

    /// Parses and validates edited TOML; fails closed leaving `profile` untouched on error.
    public mutating func applyRawToml(_ rawToml: String) throws {
        var parsed = try SentinelTomlCodec.decode(
            rawToml,
            defaultOrigin: profile.origin,
            homeDirectory: homeDirectory
        )
        if parsed.configUi.isEmpty {
            parsed.configUi = SentinelGenUiProfileBuilder.defaultConfigUi(for: parsed)
        }
        let diff = SentinelProfileKeyPathBinder.diffKeyPaths(from: profile, to: parsed)
        profile = parsed
        tomlText = rawToml
        changedKeyPaths = Set(diff)
    }

    public mutating func applyDraft(_ draft: SentinelGenUiDraft) throws {
        var updated = draft.profile
        if updated.configUi.isEmpty {
            updated.configUi = SentinelGenUiProfileBuilder.defaultConfigUi(for: updated)
        }
        let encoded = try SentinelTomlCodec.encode(updated, homeDirectory: homeDirectory)
        profile = updated
        tomlText = encoded
        changedKeyPaths = Set(draft.changedKeyPaths)
        rationale = draft.rationale
        providerUsed = draft.providerUsed
        warnings = draft.warnings
    }

    public func runPreview(
        using simulator: SentinelDryRunSimulator = SentinelDryRunSimulator(),
        globalMode: SentinelGlobalMode = .observeOnly
    ) async -> SentinelSimulationSummary {
        await simulator.simulate(
            profiles: [profile],
            globalMode: globalMode,
            includeDisabled: true,
            maxCandidatesPerProfile: 80,
            maxScanSeconds: 2.5
        )
    }
}
