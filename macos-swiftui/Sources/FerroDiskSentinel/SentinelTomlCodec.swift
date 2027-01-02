import FerroDiskScanner
import Foundation

// MARK: - Strict TOML Codec & Validator (Zero Arbitrary Shell Strings)

public enum SentinelTomlCodec {
    private static let forbiddenKeys: Set<String> = [
        "command", "cmd", "shell", "script", "exec", "run",
        "sh", "bash", "zsh", "args", "argv", "eval", "spawn",
        "shell_command", "pre_hook", "post_hook", "hook",
    ]

    private static let forbiddenShellSubstrings: [String] = [
        "$(", "`", "&&", "||", ";", "|", "\n", "\r",
        "bash -c", "sh -c", "zsh -c", "/bin/sh", "/bin/bash", "rm -rf",
    ]

    private static let protectedPrefixes: [String] = [
        "/System", "/usr", "/bin", "/sbin", "/Library/Apple",
        "/private/var/db", "/var/db", "/private/var/vm", "/var/vm",
    ]

    private static let allowedScalarKeyPaths: Set<String> = [
        "enabled",
        "priority",
        "mode",
        "category",
        "guards.min_age_hours",
        "guards.require_git_clean_merged",
        "guards.require_no_open_handles",
        "guards.require_on_ac_power",
        "guards.exclude_globs",
        "action.kind",
        "action.adapter",
        "budget.max_bytes_per_run",
        "budget.max_files_per_run",
        "budget.cooldown_minutes",
    ]

    private static let allowedTriggerSubfields: Set<String> = [
        "kind",
        "path_glob",
        "min_growth_mb",
        "min_inode_delta",
        "above_size_mb",
        "window_hours",
        "headroom_below_percent",
        "interval_minutes",
    ]

    // MARK: - Public Decode / Validate / Encode

    public static func decode(
        _ contents: String,
        defaultOrigin: SentinelProfileOrigin = .user,
        homeDirectory: String = NSHomeDirectory()
    ) throws -> SentinelJobProfile {
        let lines = contents.components(separatedBy: .newlines)

        var section = ""
        var schemaVersion: Int?
        var id = ""
        var name = ""
        var description: String?
        var category: SentinelCategory?
        var enabled = true
        var priority = 50
        var mode: SentinelOperatingMode = .observeOnly
        var origin: SentinelProfileOrigin = defaultOrigin

        var triggers: [RawTrigger] = []
        var guards = SentinelGuards.default
        var actionKind: SentinelActionKind = .notifyOnly
        var rawAdapter = ""
        var budget = SentinelBudget.default
        var configUi: [RawConfigField] = []

        var idx = 0
        while idx < lines.count {
            let lineNo = idx + 1
            let trimmed = stripInlineComment(lines[idx]).trimmingCharacters(in: .whitespaces)
            idx += 1
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("[[") && trimmed.hasSuffix("]]") {
                section = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if section == "triggers" {
                    triggers.append(RawTrigger())
                } else if section == "config_ui" {
                    configUi.append(RawConfigField())
                } else {
                    throw SentinelValidationError.malformedToml(lineNo, "Unsupported array table [[\(section)]]")
                }
                continue
            }

            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                section = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                guard ["guards", "action", "budget"].contains(section) else {
                    throw SentinelValidationError.malformedToml(lineNo, "Unsupported table [\(section)]")
                }
                continue
            }

            guard let eq = trimmed.firstIndex(of: "=") else {
                throw SentinelValidationError.malformedToml(lineNo, "Expected key = value")
            }
            let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
            var val = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)

            // Support multi-line arrays (`key = [\n ... \n]`)
            if val.hasPrefix("[") && !hasBalancedBrackets(val) {
                while idx < lines.count && !hasBalancedBrackets(val) {
                    let nextPart = stripInlineComment(lines[idx]).trimmingCharacters(in: .whitespaces)
                    idx += 1
                    if !nextPart.isEmpty {
                        val += " " + nextPart
                    }
                }
                if !hasBalancedBrackets(val) {
                    throw SentinelValidationError.malformedToml(lineNo, "Unterminated array for '\(key)'")
                }
            }

            if forbiddenKeys.contains(key.lowercased()) {
                throw SentinelValidationError.forbiddenShellConstruct("key '\(key)' is prohibited")
            }

            switch section {
            case "":
                switch key {
                case "schema_version":
                    guard let v = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("schema_version", "must be integer")
                    }
                    schemaVersion = v
                case "id":
                    id = try parseTomlString(val, field: "id")
                case "name":
                    name = try parseTomlString(val, field: "name")
                case "description":
                    description = try parseTomlString(val, field: "description")
                case "category":
                    let raw = try parseTomlString(val, field: "category")
                    guard let parsed = SentinelCategory(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("category", "unknown category '\(raw)'")
                    }
                    category = parsed
                case "enabled":
                    enabled = try parseTomlBool(val, field: "enabled")
                case "priority":
                    guard let p = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("priority", "must be integer")
                    }
                    priority = p
                case "mode":
                    let raw = try parseTomlString(val, field: "mode")
                    guard let parsed = SentinelOperatingMode(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("mode", "unknown mode '\(raw)'")
                    }
                    mode = parsed
                case "origin":
                    let raw = try parseTomlString(val, field: "origin")
                    guard let parsed = SentinelProfileOrigin(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("origin", "unknown origin '\(raw)'")
                    }
                    origin = parsed
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown top-level key '\(key)'")
                }

            case "triggers":
                guard !triggers.isEmpty else {
                    throw SentinelValidationError.malformedToml(lineNo, "Trigger field outside [[triggers]]")
                }
                let tIdx = triggers.count - 1
                switch key {
                case "kind":
                    let raw = try parseTomlString(val, field: "triggers.kind")
                    guard let parsed = SentinelTriggerKind(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("triggers.kind", "unknown kind '\(raw)'")
                    }
                    triggers[tIdx].kind = parsed
                case "path_glob":
                    triggers[tIdx].pathGlob = try parseTomlString(val, field: "triggers.path_glob")
                case "min_growth_mb":
                    guard let v = Int64(val) else {
                        throw SentinelValidationError.invalidFieldValue("min_growth_mb", "must be integer")
                    }
                    triggers[tIdx].minGrowthMB = v
                case "min_inode_delta":
                    guard let v = Int64(val) else {
                        throw SentinelValidationError.invalidFieldValue("min_inode_delta", "must be integer")
                    }
                    triggers[tIdx].minInodeDelta = v
                case "above_size_mb":
                    guard let v = Int64(val) else {
                        throw SentinelValidationError.invalidFieldValue("above_size_mb", "must be integer")
                    }
                    triggers[tIdx].aboveSizeMB = v
                case "window_hours":
                    guard let v = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("window_hours", "must be integer")
                    }
                    triggers[tIdx].windowHours = v
                case "headroom_below_percent":
                    guard let v = Double(val) else {
                        throw SentinelValidationError.invalidFieldValue("headroom_below_percent", "must be number")
                    }
                    triggers[tIdx].headroomBelowPercent = v
                case "interval_minutes":
                    guard let v = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("interval_minutes", "must be integer")
                    }
                    triggers[tIdx].intervalMinutes = v
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown trigger key '\(key)'")
                }

            case "guards":
                switch key {
                case "min_age_hours":
                    guard let v = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("guards.min_age_hours", "must be integer")
                    }
                    guards.minAgeHours = v
                case "require_git_clean_merged":
                    guards.requireGitCleanMerged = try parseTomlBool(val, field: "guards.require_git_clean_merged")
                case "require_no_open_handles":
                    guards.requireNoOpenHandles = try parseTomlBool(val, field: "guards.require_no_open_handles")
                case "require_on_ac_power":
                    guards.requireOnAcPower = try parseTomlBool(val, field: "guards.require_on_ac_power")
                case "exclude_globs":
                    guards.excludeGlobs = try parseTomlStringArray(val, field: "guards.exclude_globs")
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown guards key '\(key)'")
                }

            case "action":
                switch key {
                case "kind":
                    let raw = try parseTomlString(val, field: "action.kind")
                    guard let parsed = SentinelActionKind(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("action.kind", "unknown kind '\(raw)'")
                    }
                    actionKind = parsed
                case "adapter":
                    rawAdapter = try parseTomlString(val, field: "action.adapter")
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown action key '\(key)'")
                }

            case "budget":
                switch key {
                case "max_bytes_per_run":
                    guard let v = Int64(val) else {
                        throw SentinelValidationError.invalidFieldValue("budget.max_bytes_per_run", "must be integer")
                    }
                    budget.maxBytesPerRun = v
                case "max_files_per_run":
                    guard let v = Int64(val) else {
                        throw SentinelValidationError.invalidFieldValue("budget.max_files_per_run", "must be integer")
                    }
                    budget.maxFilesPerRun = v
                case "cooldown_minutes":
                    guard let v = Int(val) else {
                        throw SentinelValidationError.invalidFieldValue("budget.cooldown_minutes", "must be integer")
                    }
                    budget.cooldownMinutes = v
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown budget key '\(key)'")
                }

            case "config_ui":
                guard !configUi.isEmpty else {
                    throw SentinelValidationError.malformedToml(lineNo, "config_ui field outside [[config_ui]]")
                }
                let cIdx = configUi.count - 1
                switch key {
                case "key_path":
                    configUi[cIdx].keyPath = try parseTomlString(val, field: "config_ui.key_path")
                case "label":
                    configUi[cIdx].label = try parseTomlString(val, field: "config_ui.label")
                case "control":
                    let raw = try parseTomlString(val, field: "config_ui.control")
                    guard let parsed = SentinelConfigControlKind(rawValue: raw) else {
                        throw SentinelValidationError.invalidFieldValue("config_ui.control", "unknown control '\(raw)'")
                    }
                    configUi[cIdx].control = parsed
                case "min_value":
                    guard let v = Double(val) else {
                        throw SentinelValidationError.invalidFieldValue("config_ui.min_value", "must be number")
                    }
                    configUi[cIdx].minValue = v
                case "max_value":
                    guard let v = Double(val) else {
                        throw SentinelValidationError.invalidFieldValue("config_ui.max_value", "must be number")
                    }
                    configUi[cIdx].maxValue = v
                case "step":
                    guard let v = Double(val) else {
                        throw SentinelValidationError.invalidFieldValue("config_ui.step", "must be number")
                    }
                    configUi[cIdx].step = v
                case "options":
                    configUi[cIdx].options = try parseTomlStringArray(val, field: "config_ui.options")
                case "help_text":
                    configUi[cIdx].helpText = try parseTomlString(val, field: "config_ui.help_text")
                default:
                    throw SentinelValidationError.malformedToml(lineNo, "Unknown config_ui key '\(key)'")
                }

            default:
                throw SentinelValidationError.malformedToml(lineNo, "Unexpected section '\(section)'")
            }
        }

        let resolvedVersion = schemaVersion ?? 0
        guard resolvedVersion == SentinelJobProfile.currentSchemaVersion else {
            throw SentinelValidationError.unsupportedSchemaVersion(resolvedVersion)
        }
        guard let resolvedCategory = category else {
            throw SentinelValidationError.missingRequiredField("category")
        }

        let resolvedAdapter: SentinelToolAdapter?
        if rawAdapter.isEmpty {
            resolvedAdapter = nil
        } else {
            guard let parsed = SentinelToolAdapter(rawValue: rawAdapter) else {
                throw SentinelValidationError.unsupportedToolAdapter(rawAdapter)
            }
            resolvedAdapter = parsed
        }

        let builtTriggers: [SentinelTrigger] = try triggers.map { raw in
            guard let kind = raw.kind else {
                throw SentinelValidationError.missingRequiredField("triggers.kind")
            }
            return SentinelTrigger(
                kind: kind,
                pathGlob: raw.pathGlob,
                minGrowthMB: raw.minGrowthMB,
                minInodeDelta: raw.minInodeDelta,
                aboveSizeMB: raw.aboveSizeMB,
                windowHours: raw.windowHours,
                headroomBelowPercent: raw.headroomBelowPercent,
                intervalMinutes: raw.intervalMinutes
            )
        }

        let builtConfigUi: [SentinelConfigField] = try configUi.map { raw in
            guard let kp = raw.keyPath, !kp.isEmpty else {
                throw SentinelValidationError.missingRequiredField("config_ui.key_path")
            }
            guard let lbl = raw.label, !lbl.isEmpty else {
                throw SentinelValidationError.missingRequiredField("config_ui.label")
            }
            guard let ctrl = raw.control else {
                throw SentinelValidationError.missingRequiredField("config_ui.control")
            }
            return SentinelConfigField(
                keyPath: kp,
                label: lbl,
                control: ctrl,
                minValue: raw.minValue,
                maxValue: raw.maxValue,
                step: raw.step,
                options: raw.options,
                helpText: raw.helpText
            )
        }

        let profile = SentinelJobProfile(
            schemaVersion: resolvedVersion,
            id: id,
            name: name,
            description: description,
            category: resolvedCategory,
            enabled: enabled,
            priority: priority,
            mode: mode,
            origin: origin,
            triggers: builtTriggers,
            guards: guards,
            action: SentinelAction(kind: actionKind, adapter: resolvedAdapter),
            budget: budget,
            configUi: builtConfigUi
        )

        try validate(profile, homeDirectory: homeDirectory)
        return profile
    }

    public static func validate(
        _ profile: SentinelJobProfile,
        homeDirectory: String = NSHomeDirectory()
    ) throws {
        guard profile.schemaVersion == SentinelJobProfile.currentSchemaVersion else {
            throw SentinelValidationError.unsupportedSchemaVersion(profile.schemaVersion)
        }

        let idTrimmed = profile.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idTrimmed.isEmpty else {
            throw SentinelValidationError.missingRequiredField("id")
        }
        let validId = idTrimmed.allSatisfy { ch in
            ch.isASCII && (ch.isLowercase || ch.isNumber || ch == "-" || ch == "_")
        } && (idTrimmed.first?.isLetter == true || idTrimmed.first?.isNumber == true)
        guard validId, idTrimmed.count <= 64 else {
            throw SentinelValidationError.invalidProfileId(profile.id)
        }

        guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SentinelValidationError.missingRequiredField("name")
        }

        guard !profile.triggers.isEmpty else {
            throw SentinelValidationError.missingRequiredField("triggers")
        }

        if profile.action.kind == .toolAdapter, profile.action.adapter == nil {
            throw SentinelValidationError.unsupportedToolAdapter("")
        }

        for trigger in profile.triggers {
            if let glob = trigger.pathGlob, !glob.isEmpty {
                try validateSafePathGlob(glob, homeDirectory: homeDirectory, allowBroadRoot: false)
            } else if trigger.kind == .pathWatch {
                throw SentinelValidationError.missingRequiredField("triggers.path_glob")
            }
            if let pct = trigger.headroomBelowPercent, (pct <= 0 || pct >= 100) {
                throw SentinelValidationError.invalidFieldValue("headroom_below_percent", "must be in (0, 100)")
            }
        }

        for exclude in profile.guards.excludeGlobs {
            try rejectShellInjection(exclude, context: "guards.exclude_globs")
        }

        if profile.budget.maxBytesPerRun < 0 {
            throw SentinelValidationError.invalidFieldValue("budget.max_bytes_per_run", "cannot be negative")
        }
        if profile.budget.maxFilesPerRun < 0 {
            throw SentinelValidationError.invalidFieldValue("budget.max_files_per_run", "cannot be negative")
        }

        for field in profile.configUi {
            try validateConfigUiKeyPath(field.keyPath, triggerCount: profile.triggers.count)
        }
    }

    public static func validateConfigUiKeyPath(_ keyPath: String, triggerCount: Int) throws {
        if allowedScalarKeyPaths.contains(keyPath) {
            return
        }
        if keyPath.hasPrefix("triggers["),
           let closeBracket = keyPath.firstIndex(of: "]"),
           let dotAfter = keyPath.index(closeBracket, offsetBy: 1, limitedBy: keyPath.endIndex),
           dotAfter < keyPath.endIndex,
           keyPath[dotAfter] == "." {
            let idxStr = String(keyPath[keyPath.index(keyPath.startIndex, offsetBy: 9)..<closeBracket])
            let subKey = String(keyPath[keyPath.index(after: dotAfter)...])
            if let idx = Int(idxStr), idx >= 0, idx < max(1, triggerCount), allowedTriggerSubfields.contains(subKey) {
                return
            }
        }
        throw SentinelValidationError.invalidConfigUiKeyPath(keyPath)
    }

    public static func encode(_ profile: SentinelJobProfile, homeDirectory: String = NSHomeDirectory()) throws -> String {
        try validate(profile, homeDirectory: homeDirectory)

        var lines: [String] = []
        lines.append("schema_version = \(profile.schemaVersion)")
        lines.append("id = \"\(escapeToml(profile.id))\"")
        lines.append("name = \"\(escapeToml(profile.name))\"")
        if let desc = profile.description, !desc.isEmpty {
            lines.append("description = \"\(escapeToml(desc))\"")
        }
        lines.append("category = \"\(profile.category.rawValue)\"")
        lines.append("enabled = \(profile.enabled ? "true" : "false")")
        lines.append("priority = \(profile.priority)")
        lines.append("mode = \"\(profile.mode.rawValue)\"")
        lines.append("origin = \"\(profile.origin.rawValue)\"")
        lines.append("")

        for trigger in profile.triggers {
            lines.append("[[triggers]]")
            lines.append("kind = \"\(trigger.kind.rawValue)\"")
            if let pathGlob = trigger.pathGlob, !pathGlob.isEmpty {
                lines.append("path_glob = \"\(escapeToml(pathGlob))\"")
            }
            if let minGrowthMB = trigger.minGrowthMB {
                lines.append("min_growth_mb = \(minGrowthMB)")
            }
            if let minInodeDelta = trigger.minInodeDelta {
                lines.append("min_inode_delta = \(minInodeDelta)")
            }
            if let aboveSizeMB = trigger.aboveSizeMB {
                lines.append("above_size_mb = \(aboveSizeMB)")
            }
            if let windowHours = trigger.windowHours {
                lines.append("window_hours = \(windowHours)")
            }
            if let pct = trigger.headroomBelowPercent {
                lines.append("headroom_below_percent = \(formatNumber(pct))")
            }
            if let interval = trigger.intervalMinutes {
                lines.append("interval_minutes = \(interval)")
            }
            lines.append("")
        }

        lines.append("[guards]")
        lines.append("min_age_hours = \(profile.guards.minAgeHours)")
        lines.append("require_git_clean_merged = \(profile.guards.requireGitCleanMerged ? "true" : "false")")
        lines.append("require_no_open_handles = \(profile.guards.requireNoOpenHandles ? "true" : "false")")
        lines.append("require_on_ac_power = \(profile.guards.requireOnAcPower ? "true" : "false")")
        if profile.guards.excludeGlobs.isEmpty {
            lines.append("exclude_globs = []")
        } else {
            lines.append("exclude_globs = [")
            for (idx, glob) in profile.guards.excludeGlobs.enumerated() {
                let comma = idx + 1 < profile.guards.excludeGlobs.count ? "," : ""
                lines.append("  \"\(escapeToml(glob))\"\(comma)")
            }
            lines.append("]")
        }
        lines.append("")

        lines.append("[action]")
        lines.append("kind = \"\(profile.action.kind.rawValue)\"")
        lines.append("adapter = \"\(profile.action.adapter?.rawValue ?? "")\"")
        lines.append("")

        lines.append("[budget]")
        lines.append("max_bytes_per_run = \(profile.budget.maxBytesPerRun)")
        lines.append("max_files_per_run = \(profile.budget.maxFilesPerRun)")
        lines.append("cooldown_minutes = \(profile.budget.cooldownMinutes)")

        for field in profile.configUi {
            lines.append("")
            lines.append("[[config_ui]]")
            lines.append("key_path = \"\(escapeToml(field.keyPath))\"")
            lines.append("label = \"\(escapeToml(field.label))\"")
            lines.append("control = \"\(field.control.rawValue)\"")
            if let minV = field.minValue {
                lines.append("min_value = \(formatNumber(minV))")
            }
            if let maxV = field.maxValue {
                lines.append("max_value = \(formatNumber(maxV))")
            }
            if let step = field.step {
                lines.append("step = \(formatNumber(step))")
            }
            if let opts = field.options, !opts.isEmpty {
                let rendered = opts.map { "\"\(escapeToml($0))\"" }.joined(separator: ", ")
                lines.append("options = [\(rendered)]")
            }
            if let help = field.helpText, !help.isEmpty {
                lines.append("help_text = \"\(escapeToml(help))\"")
            }
        }

        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: - Path & Shell Safety Helpers

    public static func validateSafePathGlob(
        _ rawGlob: String,
        homeDirectory: String = NSHomeDirectory(),
        allowBroadRoot: Bool = false
    ) throws {
        try rejectShellInjection(rawGlob, context: "path_glob")
        let expanded = expandPathPrefix(rawGlob, homeDirectory: homeDirectory)
        let prefix = staticPrefixBeforeWildcard(expanded)
        let stdPrefix = URL(fileURLWithPath: prefix).standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path

        if !allowBroadRoot {
            if stdPrefix == "/" || stdPrefix == "/Applications" || stdPrefix == stdHome {
                // Allow watching `~/**` ONLY if explicitly non-wildcard root? No — force a subdirectory unless it's an index_delta broad watch.
                if rawGlob == "/" || rawGlob == "/*" || rawGlob == "~" || rawGlob == "~/*" || rawGlob == "/Applications" || rawGlob == "/Applications/*" {
                    throw SentinelValidationError.protectedTargetPath(rawGlob)
                }
            }
        }

        for protected in protectedPrefixes {
            if stdPrefix == protected || stdPrefix.hasPrefix(protected + "/") {
                throw SentinelValidationError.protectedTargetPath(rawGlob)
            }
        }
    }

    public static func expandPathPrefix(_ raw: String, homeDirectory: String = NSHomeDirectory()) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" { return homeDirectory }
        if trimmed.hasPrefix("~/") {
            return homeDirectory + String(trimmed.dropFirst(1))
        }
        return trimmed
    }

    private static func staticPrefixBeforeWildcard(_ path: String) -> String {
        var result = ""
        for ch in path {
            if ch == "*" || ch == "?" || ch == "{" || ch == "[" {
                break
            }
            result.append(ch)
        }
        if result.hasSuffix("/") && result.count > 1 {
            result.removeLast()
        }
        return result.isEmpty ? "/" : result
    }

    private static func rejectShellInjection(_ value: String, context: String) throws {
        for bad in forbiddenShellSubstrings {
            if value.contains(bad) {
                throw SentinelValidationError.forbiddenShellConstruct("\(context) contains '\(bad)'")
            }
        }
    }

    // MARK: - TOML Primitives

    private struct RawTrigger {
        var kind: SentinelTriggerKind?
        var pathGlob: String?
        var minGrowthMB: Int64?
        var minInodeDelta: Int64?
        var aboveSizeMB: Int64?
        var windowHours: Int?
        var headroomBelowPercent: Double?
        var intervalMinutes: Int?
    }

    private struct RawConfigField {
        var keyPath: String?
        var label: String?
        var control: SentinelConfigControlKind?
        var minValue: Double?
        var maxValue: Double?
        var step: Double?
        var options: [String]?
        var helpText: String?
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inQuotes = false
        var escaped = false
        var out = ""
        out.reserveCapacity(line.count)
        for ch in line {
            if inQuotes {
                if escaped {
                    out.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    out.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    inQuotes = false
                    out.append(ch)
                } else {
                    out.append(ch)
                }
            } else {
                if ch == "#" {
                    break
                }
                if ch == "\"" {
                    inQuotes = true
                }
                out.append(ch)
            }
        }
        return out
    }

    private static func hasBalancedBrackets(_ text: String) -> Bool {
        var depth = 0
        var inQuotes = false
        var escaped = false
        for ch in text {
            if inQuotes {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inQuotes = false
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                }
            }
        }
        return depth == 0 && !inQuotes
    }

    private static func parseTomlString(_ raw: String, field: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == "\"", trimmed.last == "\"", trimmed.count >= 2 else {
            throw SentinelValidationError.invalidFieldValue(field, "expected quoted string")
        }
        let inner = trimmed.dropFirst().dropLast()
        var out = ""
        out.reserveCapacity(inner.count)
        var escaped = false
        for ch in inner {
            if escaped {
                switch ch {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func parseTomlBool(_ raw: String, field: String) throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespaces) {
        case "true": return true
        case "false": return false
        default: throw SentinelValidationError.invalidFieldValue(field, "expected true or false")
        }
    }

    private static func parseTomlStringArray(_ raw: String, field: String) throws -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == "[", trimmed.last == "]" else {
            throw SentinelValidationError.invalidFieldValue(field, "expected string array")
        }
        let inner = trimmed.dropFirst().dropLast()
        var items: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false
        for ch in inner {
            if inQuotes {
                if escaped {
                    switch ch {
                    case "\"": current.append("\"")
                    case "\\": current.append("\\")
                    case "n": current.append("\n")
                    case "t": current.append("\t")
                    default: current.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inQuotes = false
                    items.append(current)
                    current = ""
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
                current = ""
            }
        }
        if inQuotes {
            throw SentinelValidationError.invalidFieldValue(field, "unterminated string in array")
        }
        return items
    }

    private static func escapeToml(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(value)
    }
}
