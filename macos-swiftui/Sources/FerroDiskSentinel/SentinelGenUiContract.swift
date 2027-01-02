import FerroDiskAcp
import Foundation

// MARK: - Generative UI Profile Builder Contract

public enum SentinelGenUiValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case stringList([String])
}

public struct SentinelGenUiDraft: Codable, Sendable, Equatable {
    public let profile: SentinelJobProfile
    public let rationale: String
    public let changedKeyPaths: [String]
    public let providerUsed: String
    public let warnings: [String]

    public init(
        profile: SentinelJobProfile,
        rationale: String,
        changedKeyPaths: [String] = [],
        providerUsed: String,
        warnings: [String] = []
    ) {
        self.profile = profile
        self.rationale = rationale
        self.changedKeyPaths = changedKeyPaths
        self.providerUsed = providerUsed
        self.warnings = warnings
    }
}

public protocol SentinelAiCompletionPort: Sendable {
    var providerName: String { get }
    func completeProfileJson(systemPrompt: String, userPrompt: String) async throws -> String
}

/// Bridges `FerroDiskAcp` (`claude` / `codex` / `ollama`) into structured JSON generation for Sentinel profiles.
public struct AcpSentinelCompletionAdapter: SentinelAiCompletionPort {
    private let probedProvider: AcpProbedProvider

    public var providerName: String { probedProvider.descriptor.id }

    public init(probedProvider: AcpProbedProvider) {
        self.probedProvider = probedProvider
    }

    public func completeProfileJson(systemPrompt: String, userPrompt: String) async throws -> String {
        let session = AcpSessionFactory.makeSession(for: probedProvider)
        try await session.start(config: AcpSessionConfig(
            cwd: NSHomeDirectory(),
            handshakeTimeoutSeconds: 25,
            allowMutations: false
        ))
        defer {
            Task { await session.close() }
        }

        let collector = Task<String, Never> {
            var accumulated = ""
            for await envelope in session.events {
                switch envelope.event {
                case .textMessageContent(_, let delta):
                    accumulated += delta
                case .runFinished, .runError:
                    return accumulated
                default:
                    break
                }
            }
            return accumulated
        }

        await session.sendPrompt(userPrompt, systemContext: systemPrompt, allowProposals: false)
        return await collector.value
    }
}

// MARK: - Strict Typed Key-Path Binder (Zero Reflection / Zero Untyped Escapes)

public enum SentinelProfileKeyPathBinder {
    public static func readValue(
        keyPath: String,
        from profile: SentinelJobProfile
    ) -> SentinelGenUiValue? {
        switch keyPath {
        case "enabled":
            return .bool(profile.enabled)
        case "priority":
            return .int(Int64(profile.priority))
        case "mode":
            return .string(profile.mode.rawValue)
        case "category":
            return .string(profile.category.rawValue)
        case "guards.min_age_hours":
            return .int(Int64(profile.guards.minAgeHours))
        case "guards.require_git_clean_merged":
            return .bool(profile.guards.requireGitCleanMerged)
        case "guards.require_no_open_handles":
            return .bool(profile.guards.requireNoOpenHandles)
        case "guards.require_on_ac_power":
            return .bool(profile.guards.requireOnAcPower)
        case "guards.exclude_globs":
            return .stringList(profile.guards.excludeGlobs)
        case "action.kind":
            return .string(profile.action.kind.rawValue)
        case "action.adapter":
            return .string(profile.action.adapter?.rawValue ?? "")
        case "budget.max_bytes_per_run":
            return .int(profile.budget.maxBytesPerRun)
        case "budget.max_files_per_run":
            return .int(profile.budget.maxFilesPerRun)
        case "budget.cooldown_minutes":
            return .int(Int64(profile.budget.cooldownMinutes))
        default:
            if let (idx, subKey) = parseTriggerKeyPath(keyPath),
               idx >= 0, idx < profile.triggers.count {
                let trigger = profile.triggers[idx]
                switch subKey {
                case "kind": return .string(trigger.kind.rawValue)
                case "path_glob": return .string(trigger.pathGlob ?? "")
                case "min_growth_mb": return .int(trigger.minGrowthMB ?? 0)
                case "min_inode_delta": return .int(trigger.minInodeDelta ?? 0)
                case "above_size_mb": return .int(trigger.aboveSizeMB ?? 0)
                case "window_hours": return .int(Int64(trigger.windowHours ?? 24))
                case "headroom_below_percent": return .double(trigger.headroomBelowPercent ?? 15.0)
                case "interval_minutes": return .int(Int64(trigger.intervalMinutes ?? 60))
                default: return nil
                }
            }
            return nil
        }
    }

    public static func applyValue(
        _ value: SentinelGenUiValue,
        at keyPath: String,
        to profile: inout SentinelJobProfile,
        homeDirectory: String = NSHomeDirectory()
    ) throws {
        try SentinelTomlCodec.validateConfigUiKeyPath(keyPath, triggerCount: profile.triggers.count)
        var candidate = profile

        switch keyPath {
        case "enabled":
            guard case .bool(let v) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected boolean")
            }
            candidate.enabled = v
        case "priority":
            guard let v = intValue(value) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
            }
            candidate.priority = Int(max(1, min(999, v)))
        case "mode":
            guard case .string(let raw) = value, let m = SentinelOperatingMode(rawValue: raw) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "unknown mode")
            }
            candidate.mode = m
        case "category":
            guard case .string(let raw) = value, let c = SentinelCategory(rawValue: raw) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "unknown category")
            }
            candidate.category = c
        case "guards.min_age_hours":
            guard let v = intValue(value) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
            }
            candidate.guards.minAgeHours = Int(max(0, v))
        case "guards.require_git_clean_merged":
            guard case .bool(let v) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected boolean")
            }
            candidate.guards.requireGitCleanMerged = v
        case "guards.require_no_open_handles":
            guard case .bool(let v) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected boolean")
            }
            candidate.guards.requireNoOpenHandles = v
        case "guards.require_on_ac_power":
            guard case .bool(let v) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected boolean")
            }
            candidate.guards.requireOnAcPower = v
        case "guards.exclude_globs":
            guard case .stringList(let list) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected string array")
            }
            candidate.guards.excludeGlobs = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        case "action.kind":
            guard case .string(let raw) = value, let k = SentinelActionKind(rawValue: raw) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "unknown action kind")
            }
            candidate.action.kind = k
        case "action.adapter":
            guard case .string(let raw) = value else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected string")
            }
            if raw.isEmpty {
                candidate.action.adapter = nil
            } else {
                guard let parsed = SentinelToolAdapter(rawValue: raw) else {
                    throw SentinelValidationError.unsupportedToolAdapter(raw)
                }
                candidate.action.adapter = parsed
            }
        case "budget.max_bytes_per_run":
            guard let v = intValue(value) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
            }
            candidate.budget.maxBytesPerRun = max(0, v)
        case "budget.max_files_per_run":
            guard let v = intValue(value) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
            }
            candidate.budget.maxFilesPerRun = max(0, v)
        case "budget.cooldown_minutes":
            guard let v = intValue(value) else {
                throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
            }
            candidate.budget.cooldownMinutes = Int(max(0, v))
        default:
            guard let (idx, subKey) = parseTriggerKeyPath(keyPath),
                  idx >= 0, idx < candidate.triggers.count else {
                throw SentinelValidationError.invalidConfigUiKeyPath(keyPath)
            }
            switch subKey {
            case "kind":
                guard case .string(let raw) = value, let k = SentinelTriggerKind(rawValue: raw) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "unknown trigger kind")
                }
                candidate.triggers[idx].kind = k
            case "path_glob":
                if case .string(let s) = value {
                    candidate.triggers[idx].pathGlob = s.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if case .stringList(let list) = value, let first = list.first {
                    candidate.triggers[idx].pathGlob = first.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected path glob")
                }
            case "min_growth_mb":
                guard let v = intValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
                }
                candidate.triggers[idx].minGrowthMB = max(1, v)
            case "min_inode_delta":
                guard let v = intValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
                }
                candidate.triggers[idx].minInodeDelta = max(1, v)
            case "above_size_mb":
                guard let v = intValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
                }
                candidate.triggers[idx].aboveSizeMB = max(1, v)
            case "window_hours":
                guard let v = intValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
                }
                candidate.triggers[idx].windowHours = Int(max(1, v))
            case "headroom_below_percent":
                guard let v = doubleValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected number")
                }
                candidate.triggers[idx].headroomBelowPercent = v
            case "interval_minutes":
                guard let v = intValue(value) else {
                    throw SentinelValidationError.invalidFieldValue(keyPath, "expected integer")
                }
                candidate.triggers[idx].intervalMinutes = Int(max(5, v))
            default:
                throw SentinelValidationError.invalidConfigUiKeyPath(keyPath)
            }
        }

        // Fail-closed re-validation of the entire mutated profile.
        try SentinelTomlCodec.validate(candidate, homeDirectory: homeDirectory)
        profile = candidate
    }

    public static func diffKeyPaths(from old: SentinelJobProfile, to new: SentinelJobProfile) -> [String] {
        var changed: [String] = []
        if old.enabled != new.enabled { changed.append("enabled") }
        if old.priority != new.priority { changed.append("priority") }
        if old.mode != new.mode { changed.append("mode") }
        if old.category != new.category { changed.append("category") }
        if old.guards.minAgeHours != new.guards.minAgeHours { changed.append("guards.min_age_hours") }
        if old.guards.requireGitCleanMerged != new.guards.requireGitCleanMerged { changed.append("guards.require_git_clean_merged") }
        if old.guards.requireNoOpenHandles != new.guards.requireNoOpenHandles { changed.append("guards.require_no_open_handles") }
        if old.guards.requireOnAcPower != new.guards.requireOnAcPower { changed.append("guards.require_on_ac_power") }
        if old.guards.excludeGlobs != new.guards.excludeGlobs { changed.append("guards.exclude_globs") }
        if old.action.kind != new.action.kind { changed.append("action.kind") }
        if old.action.adapter != new.action.adapter { changed.append("action.adapter") }
        if old.budget.maxBytesPerRun != new.budget.maxBytesPerRun { changed.append("budget.max_bytes_per_run") }
        if old.budget.maxFilesPerRun != new.budget.maxFilesPerRun { changed.append("budget.max_files_per_run") }
        if old.budget.cooldownMinutes != new.budget.cooldownMinutes { changed.append("budget.cooldown_minutes") }

        let count = min(old.triggers.count, new.triggers.count)
        for i in 0..<count {
            let a = old.triggers[i]
            let b = new.triggers[i]
            if a.pathGlob != b.pathGlob { changed.append("triggers[\(i)].path_glob") }
            if a.minGrowthMB != b.minGrowthMB { changed.append("triggers[\(i)].min_growth_mb") }
            if a.minInodeDelta != b.minInodeDelta { changed.append("triggers[\(i)].min_inode_delta") }
            if a.aboveSizeMB != b.aboveSizeMB { changed.append("triggers[\(i)].above_size_mb") }
            if a.windowHours != b.windowHours { changed.append("triggers[\(i)].window_hours") }
            if a.headroomBelowPercent != b.headroomBelowPercent { changed.append("triggers[\(i)].headroom_below_percent") }
            if a.intervalMinutes != b.intervalMinutes { changed.append("triggers[\(i)].interval_minutes") }
        }
        return changed
    }

    private static func parseTriggerKeyPath(_ keyPath: String) -> (Int, String)? {
        guard keyPath.hasPrefix("triggers["),
              let close = keyPath.firstIndex(of: "]"),
              let dot = keyPath.index(close, offsetBy: 1, limitedBy: keyPath.endIndex),
              dot < keyPath.endIndex,
              keyPath[dot] == "." else {
            return nil
        }
        let idxText = String(keyPath[keyPath.index(keyPath.startIndex, offsetBy: 9)..<close])
        let subKey = String(keyPath[keyPath.index(after: dot)...])
        guard let idx = Int(idxText) else { return nil }
        return (idx, subKey)
    }

    private static func intValue(_ val: SentinelGenUiValue) -> Int64? {
        switch val {
        case .int(let i): return i
        case .double(let d): return Int64(d.rounded())
        case .string(let s): return Int64(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    private static func doubleValue(_ val: SentinelGenUiValue) -> Double? {
        switch val {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }
}

// MARK: - Generative UI Profile Builder (ACP Structured Output + Deterministic Offline Fallback)

public struct SentinelGenUiProfileBuilder: Sendable {
    private let homeDirectory: String
    private let aiCompletionPort: (any SentinelAiCompletionPort)?

    public init(
        homeDirectory: String = NSHomeDirectory(),
        aiCompletionPort: (any SentinelAiCompletionPort)? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.aiCompletionPort = aiCompletionPort
    }

    /// Generates a draft `SentinelJobProfile` + native `config_ui` controls.
    /// Draft-only: NEVER writes to disk or enables anything automatically.
    public func generate(
        prompt: String,
        baseProfile: SentinelJobProfile? = nil
    ) async throws -> SentinelGenUiDraft {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SentinelValidationError.missingRequiredField("prompt")
        }

        var warnings: [String] = []

        if let ai = aiCompletionPort {
            let systemPrompt = Self.buildSystemPrompt(baseProfile: baseProfile)
            if let raw = try? await ai.completeProfileJson(systemPrompt: systemPrompt, userPrompt: trimmed),
               let parsed = Self.decodeValidatedAiEnvelope(raw, baseProfile: baseProfile, homeDirectory: homeDirectory) {
                let changed = baseProfile.map { SentinelProfileKeyPathBinder.diffKeyPaths(from: $0, to: parsed.profile) } ?? []
                return SentinelGenUiDraft(
                    profile: parsed.profile,
                    rationale: parsed.rationale,
                    changedKeyPaths: changed,
                    providerUsed: ai.providerName,
                    warnings: warnings
                )
            } else {
                warnings.append("AI provider output failed strict schema validation; fell back to deterministic offline builder.")
            }
        }

        let offline = buildOfflineProfile(prompt: trimmed, baseProfile: baseProfile)
        try SentinelTomlCodec.validate(offline.profile, homeDirectory: homeDirectory)
        let changed = baseProfile.map { SentinelProfileKeyPathBinder.diffKeyPaths(from: $0, to: offline.profile) } ?? []
        return SentinelGenUiDraft(
            profile: offline.profile,
            rationale: offline.rationale,
            changedKeyPaths: changed,
            providerUsed: "offline-template",
            warnings: warnings
        )
    }

    // MARK: - Default Config UI Synthesizer

    public static func defaultConfigUi(for profile: SentinelJobProfile) -> [SentinelConfigField] {
        var fields: [SentinelConfigField] = [
            SentinelConfigField(
                keyPath: "mode",
                label: "Operating Mode",
                control: .segmented,
                options: [
                    SentinelOperatingMode.observeOnly.rawValue,
                    SentinelOperatingMode.autoTrash.rawValue,
                    SentinelOperatingMode.guardedReclaim.rawValue,
                ],
                helpText: "Observe & Alert never deletes files; Auto-Trash moves matches to Trash."
            ),
        ]

        if let firstTrigger = profile.triggers.first {
            if firstTrigger.pathGlob != nil {
                fields.append(SentinelConfigField(
                    keyPath: "triggers[0].path_glob",
                    label: "Target Path Pattern",
                    control: .pathGlobList,
                    helpText: "Protected macOS system roots are blocked automatically."
                ))
            }
            if firstTrigger.minGrowthMB != nil {
                fields.append(SentinelConfigField(
                    keyPath: "triggers[0].min_growth_mb",
                    label: "Growth Alert Threshold",
                    control: .byteSizeInput,
                    minValue: 64,
                    maxValue: 524_288,
                    step: 256,
                    helpText: "Trigger when matching folders grow by at least this amount."
                ))
            }
            if firstTrigger.minInodeDelta != nil {
                fields.append(SentinelConfigField(
                    keyPath: "triggers[0].min_inode_delta",
                    label: "Inode Spike Threshold",
                    control: .stepper,
                    minValue: 1_000,
                    maxValue: 500_000,
                    step: 5_000,
                    helpText: "Detect clone or temp-file inode storms."
                ))
            }
            if firstTrigger.windowHours != nil {
                fields.append(SentinelConfigField(
                    keyPath: "triggers[0].window_hours",
                    label: "Observation Window (Hours)",
                    control: .stepper,
                    minValue: 1,
                    maxValue: 720,
                    step: 1,
                    helpText: "Time window used to measure growth velocity."
                ))
            }
            if firstTrigger.headroomBelowPercent != nil {
                fields.append(SentinelConfigField(
                    keyPath: "triggers[0].headroom_below_percent",
                    label: "Low Headroom Threshold (%)",
                    control: .stepper,
                    minValue: 3,
                    maxValue: 40,
                    step: 1,
                    helpText: "Fire when free space drops below this percentage."
                ))
            }
        }

        fields.append(contentsOf: [
            SentinelConfigField(
                keyPath: "guards.min_age_hours",
                label: "Minimum Age (Hours)",
                control: .stepper,
                minValue: 0,
                maxValue: 2_160,
                step: 12,
                helpText: "Skip any file or directory modified more recently than this."
            ),
            SentinelConfigField(
                keyPath: "guards.require_no_open_handles",
                label: "Skip Active Open File Handles",
                control: .toggle,
                helpText: "Blocks cleanup while any running process holds an open file descriptor."
            ),
            SentinelConfigField(
                keyPath: "guards.require_on_ac_power",
                label: "Run Only on AC Power",
                control: .toggle,
                helpText: "Pause automated runs while on battery."
            ),
            SentinelConfigField(
                keyPath: "guards.exclude_globs",
                label: "Protected Exclusions",
                control: .chipList,
                helpText: "Glob patterns that Sentinel will never match or touch."
            ),
            SentinelConfigField(
                keyPath: "budget.cooldown_minutes",
                label: "Cooldown Between Runs (Min)",
                control: .stepper,
                minValue: 15,
                maxValue: 10_080,
                step: 15,
                helpText: "Minimum wait before this profile runs again."
            ),
        ])

        if profile.category == .worktrees || profile.guards.requireGitCleanMerged {
            fields.append(SentinelConfigField(
                keyPath: "guards.require_git_clean_merged",
                label: "Require Clean & Merged Git Worktree",
                control: .toggle,
                helpText: "Blocks dirty, unmerged, unpushed, or primary-branch worktrees."
            ))
        }

        if profile.action.kind == .toolAdapter {
            fields.append(SentinelConfigField(
                keyPath: "action.adapter",
                label: "Allowlisted Tool Adapter",
                control: .enumPicker,
                options: SentinelToolAdapter.allCases.map(\.rawValue),
                helpText: "Built-in maintenance adapter (arbitrary shell commands are forbidden)."
            ))
        }

        return fields
    }

    // MARK: - Deterministic Offline Intent Engine

    private func buildOfflineProfile(
        prompt: String,
        baseProfile: SentinelJobProfile?
    ) -> (profile: SentinelJobProfile, rationale: String) {
        let lower = prompt.lowercased()

        // Iterative refinement on an existing profile
        if var existing = baseProfile {
            var notes: [String] = []
            if let ageHours = Self.extractMinAgeHours(from: lower) {
                existing.guards.minAgeHours = ageHours
                notes.append("Updated minimum age guard to \(ageHours) hours")
            }
            if let growthMB = Self.extractSizeMB(from: lower) {
                if !existing.triggers.isEmpty {
                    existing.triggers[0].minGrowthMB = growthMB
                    notes.append("Updated growth threshold to \(growthMB) MB")
                }
            }
            if let windowHrs = Self.extractWindowHours(from: lower) {
                if !existing.triggers.isEmpty {
                    existing.triggers[0].windowHours = windowHrs
                    notes.append("Updated window to \(windowHrs) hours")
                }
            }
            if lower.contains("ac power") || lower.contains("plugged in") || lower.contains("not on battery") {
                existing.guards.requireOnAcPower = true
                notes.append("Enabled AC-power-only guard")
            }
            if lower.contains("secret") || lower.contains("key") || lower.contains("credential") || lower.contains(".env") {
                let prefix = Self.excludePrefix(for: existing)
                for pat in ["\(prefix)*secrets*", "\(prefix)*key*", "\(prefix)*.env*"] {
                    if !existing.guards.excludeGlobs.contains(pat) {
                        existing.guards.excludeGlobs.append(pat)
                    }
                }
                notes.append("Added secret and key exclusion globs")
            }
            if lower.contains("auto-trash") || lower.contains("move to trash") || lower.contains("trash them") {
                existing.mode = .autoTrash
                existing.action = SentinelAction(kind: .trashPaths)
                notes.append("Switched profile mode to Auto-Trash Safe")
            } else if lower.contains("observe") || lower.contains("alert only") || lower.contains("notify") {
                existing.mode = .observeOnly
                existing.action = SentinelAction(kind: .notifyOnly)
                notes.append("Switched profile mode to Observe & Alert")
            }
            if existing.configUi.isEmpty {
                existing.configUi = Self.defaultConfigUi(for: existing)
            }
            let summary = notes.isEmpty
                ? "Preserved existing profile configuration."
                : notes.joined(separator: "; ") + "."
            return (existing, summary)
        }

        // Fresh profile synthesis from natural language
        let growthMB = Self.extractSizeMB(from: lower) ?? 5_120
        let windowHours = Self.extractWindowHours(from: lower) ?? 24
        let minAgeHours = Self.extractMinAgeHours(from: lower) ?? 72
        let wantsTrash = (lower.contains("auto-trash") || lower.contains("move to trash")) && !lower.contains("alert")
        let mode: SentinelOperatingMode = wantsTrash ? .autoTrash : .observeOnly
        let actionKind: SentinelActionKind = wantsTrash ? .trashPaths : .notifyOnly

        let id: String
        let name: String
        let category: SentinelCategory
        var trigger: SentinelTrigger
        var excludes: [String] = []
        var requireGit = false

        if lower.contains("bytedesk") || lower.contains("snapshot") {
            id = "bytedesk-snapshot-guard"
            name = "ByteDesk Snapshot Guard"
            category = .snapshots
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: "~/.config/bytedesk-*/{new-*,trial-*,*.before-*,code-before-*,code-20*}",
                minGrowthMB: growthMB,
                windowHours: windowHours
            )
            excludes = [
                "~/.config/bytedesk-*/*.json",
                "~/.config/bytedesk-*/*key*",
                "~/.config/bytedesk-*/secrets*",
            ]
        } else if lower.contains("worktree") {
            id = "custom-worktree-guard"
            name = "Git Worktree Guard"
            category = .worktrees
            trigger = SentinelTrigger(
                kind: .pathWatch,
                pathGlob: "~/.worktrees/**"
            )
            requireGit = true
        } else if lower.contains("llm") || lower.contains("model") || lower.contains("ollama") || lower.contains("magnitude") {
            id = "local-llm-models-guard"
            name = "Local LLM Model Watch"
            category = .models
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: "~/.ollama/models/**",
                minGrowthMB: growthMB,
                windowHours: windowHours
            )
        } else if lower.contains("dmg") || lower.contains("installer") || lower.contains("download") {
            id = "downloads-installer-guard"
            name = "Downloads Installer Watch"
            category = .installers
            trigger = SentinelTrigger(
                kind: .pathWatch,
                pathGlob: "~/Downloads/*.{dmg,pkg}"
            )
        } else if lower.contains("inode") || lower.contains("chrome") || lower.contains("temp") {
            id = "temp-inode-guard"
            name = "Temp & Inode Storm Guard"
            category = .tempInodes
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: "/private/var/folders/**",
                minInodeDelta: 25_000,
                windowHours: windowHours
            )
        } else if lower.contains("headroom") || lower.contains("free space") || lower.contains("low disk") {
            id = "low-disk-headroom-guard"
            name = "Low Disk Headroom Guard"
            category = .headroom
            trigger = SentinelTrigger(
                kind: .headroom,
                headroomBelowPercent: 15.0
            )
        } else {
            let slug = Self.slugifyPrompt(prompt)
            id = slug
            name = Self.titleizeSlug(slug)
            category = .caches
            let explicitPath = Self.extractPathToken(from: prompt) ?? "~/Library/Caches/*"
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: explicitPath,
                minGrowthMB: growthMB,
                windowHours: windowHours
            )
        }

        if lower.contains("secret") || lower.contains("key") {
            if !excludes.contains(where: { $0.contains("secrets") }) {
                excludes.append("**/secrets*")
            }
            if !excludes.contains(where: { $0.contains("key") }) {
                excludes.append("**/*key*")
            }
        }

        var profile = SentinelJobProfile(
            schemaVersion: 1,
            id: id,
            name: name,
            description: String(prompt.prefix(160)),
            category: category,
            enabled: true,
            priority: 40,
            mode: mode,
            origin: .genUi,
            triggers: [trigger],
            guards: SentinelGuards(
                minAgeHours: minAgeHours,
                requireGitCleanMerged: requireGit,
                requireNoOpenHandles: true,
                requireOnAcPower: lower.contains("ac power") || lower.contains("plugged in"),
                excludeGlobs: excludes
            ),
            action: SentinelAction(kind: actionKind),
            budget: .default,
            configUi: []
        )
        profile.configUi = Self.defaultConfigUi(for: profile)

        let rationale = "Generated validated \(category.displayLabel) profile in \(mode.displayLabel) mode with \(profile.configUi.count) native controls."
        return (profile, rationale)
    }

    // MARK: - AI Envelope Parsing & Prompt Helpers

    private static func buildSystemPrompt(baseProfile: SentinelJobProfile?) -> String {
        """
        You generate strict JSON for FerroDisk Sentinel job profiles (schema_version = 1).
        Return ONLY valid JSON with keys: {"profile": SentinelJobProfile, "rationale": "..."}.
        Hard rules:
        - NEVER include shell commands, scripts, or arbitrary executables.
        - mode MUST default to "observe_only" unless user explicitly requests trash/reclaim.
        - Only use allowlisted tool adapters if action.kind == "tool_adapter".
        - Every config_ui item must use a valid key_path and control in [stepper, toggle, segmented, chip_list, enum_picker, byte_size_input, path_glob_list].
        \(baseProfile.map { "Refine existing profile id '\($0.id)' non-destructively." } ?? "")
        """
    }

    private struct AiProfileEnvelope: Decodable {
        var profile: SentinelJobProfile
        let rationale: String?
    }

    private static func decodeValidatedAiEnvelope(
        _ rawText: String,
        baseProfile: SentinelJobProfile?,
        homeDirectory: String
    ) -> (profile: SentinelJobProfile, rationale: String)? {
        guard let start = rawText.firstIndex(of: "{"),
              let end = rawText.lastIndex(of: "}"),
              start < end else {
            return nil
        }
        let slice = String(rawText[start...end])
        guard let data = slice.data(using: .utf8),
              var decoded = try? JSONDecoder().decode(AiProfileEnvelope.self, from: data) else {
            return nil
        }
        decoded.profile.origin = .genUi
        if decoded.profile.configUi.isEmpty {
            decoded.profile.configUi = defaultConfigUi(for: decoded.profile)
        }
        do {
            try SentinelTomlCodec.validate(decoded.profile, homeDirectory: homeDirectory)
            return (decoded.profile, decoded.rationale ?? "Generated from prompt.")
        } catch {
            return nil
        }
    }

    private static func extractSizeMB(from lower: String) -> Int64? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(tb|tib|gb|gib|mb|mib)\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
              let numRange = Range(match.range(at: 1), in: lower),
              let unitRange = Range(match.range(at: 2), in: lower),
              let value = Double(lower[numRange]) else {
            return nil
        }
        let unit = String(lower[unitRange])
        switch unit {
        case "tb", "tib": return Int64((value * 1_048_576.0).rounded())
        case "gb", "gib": return Int64((value * 1_024.0).rounded())
        default: return Int64(value.rounded())
        }
    }

    private static func extractWindowHours(from lower: String) -> Int? {
        if lower.contains("in a day") || lower.contains("per day") || lower.contains("daily") {
            return 24
        }
        if lower.contains("in an hour") || lower.contains("per hour") || lower.contains("hourly") {
            return 1
        }
        let pattern = #"(?:in|within|over)\s+(?:a\s+)?(\d+)\s*(hour|hr|day|week)s?\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
              let numRange = Range(match.range(at: 1), in: lower),
              let unitRange = Range(match.range(at: 2), in: lower),
              let value = Int(lower[numRange]) else {
            return nil
        }
        let unit = String(lower[unitRange])
        if unit.hasPrefix("day") { return value * 24 }
        if unit.hasPrefix("week") { return value * 168 }
        return value
    }

    private static func extractMinAgeHours(from lower: String) -> Int? {
        let pattern = #"(?:last|older than|at least|past|modified in the last)\s+(\d+)\s*(hour|hr|day|week)s?\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: lower, range: NSRange(lower.startIndex..<lower.endIndex, in: lower)),
              let numRange = Range(match.range(at: 1), in: lower),
              let unitRange = Range(match.range(at: 2), in: lower),
              let value = Int(lower[numRange]) else {
            return nil
        }
        let unit = String(lower[unitRange])
        if unit.hasPrefix("day") { return value * 24 }
        if unit.hasPrefix("week") { return value * 168 }
        return value
    }

    private static func extractPathToken(from text: String) -> String? {
        for token in text.split(whereSeparator: \.isWhitespace) {
            let clean = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:\"'()"))
            if clean.hasPrefix("~/") || clean.hasPrefix("/private/") || clean.hasPrefix("/Users/") || clean.hasPrefix("/opt/") {
                return clean
            }
        }
        return nil
    }

    private static func excludePrefix(for profile: SentinelJobProfile) -> String {
        if let glob = profile.triggers.first?.pathGlob, glob.contains(".config/bytedesk") {
            return "~/.config/bytedesk-*/"
        }
        return "**/"
    }

    private static func slugifyPrompt(_ prompt: String) -> String {
        let words = prompt.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !["watch", "alert", "never", "touch", "that", "this", "with", "from", "they", "them"].contains($0) }
            .prefix(3)
        let joined = words.joined(separator: "-")
        return joined.isEmpty ? "custom-sentinel-guard" : "\(joined)-guard"
    }

    private static func titleizeSlug(_ slug: String) -> String {
        slug.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }
}
