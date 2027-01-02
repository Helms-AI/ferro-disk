import Foundation

// MARK: - Operating Modes & Categories

public enum SentinelGlobalMode: String, Codable, Sendable, CaseIterable, Hashable {
    case observeOnly = "observe_only"
    case autoTrash = "auto_trash"
    case guardedReclaim = "guarded_reclaim"

    public var displayLabel: String {
        switch self {
        case .observeOnly: return "Observe & Alert"
        case .autoTrash: return "Auto-Trash Safe"
        case .guardedReclaim: return "Guarded Reclaim"
        }
    }

    /// What it does to files, for the user.
    public var effect: String {
        switch self {
        case .observeOnly: return "This mode only tells you, and changes nothing."
        case .autoTrash: return "This mode may move files to the Trash."
        case .guardedReclaim: return "This mode may delete what you allowed, for good."
        }
    }

    public var rank: Int {
        switch self {
        case .observeOnly: return 0
        case .autoTrash: return 1
        case .guardedReclaim: return 2
        }
    }
}

public enum SentinelOperatingMode: String, Codable, Sendable, CaseIterable, Hashable {
    case inherit
    case observeOnly = "observe_only"
    case autoTrash = "auto_trash"
    case guardedReclaim = "guarded_reclaim"

    public var displayLabel: String {
        switch self {
        case .inherit: return "Inherit Global"
        case .observeOnly: return "Observe & Alert"
        case .autoTrash: return "Auto-Trash Safe"
        case .guardedReclaim: return "Guarded Reclaim"
        }
    }

    public var ceilingRank: Int? {
        switch self {
        case .inherit: return nil
        case .observeOnly: return 0
        case .autoTrash: return 1
        case .guardedReclaim: return 2
        }
    }

    /// Resolves effective mode by clamping a profile's requested mode to the global ceiling.
    /// Observe & Alert ceiling unconditionally blocks all automated mutations.
    public static func resolveEffective(
        profileMode: SentinelOperatingMode,
        globalCeiling: SentinelGlobalMode
    ) -> SentinelGlobalMode {
        guard let requestedRank = profileMode.ceilingRank else {
            return globalCeiling
        }
        let capped = min(requestedRank, globalCeiling.rank)
        switch capped {
        case 0: return .observeOnly
        case 1: return .autoTrash
        default: return .guardedReclaim
        }
    }
}

public enum SentinelCategory: String, Codable, Sendable, CaseIterable, Hashable {
    case caches
    case worktrees
    case models
    case snapshots
    case tempInodes = "temp_inodes"
    case installers
    case headroom
    case custom

    public var displayLabel: String {
        switch self {
        case .caches: return "Developer & App Caches"
        case .worktrees: return "Git Worktrees"
        case .models: return "Local LLM Models"
        case .snapshots: return "Snapshots & Backups"
        case .tempInodes: return "Temp & Inode Pressure"
        case .installers: return "Installers & DMGs"
        case .headroom: return "Disk Headroom"
        case .custom: return "Custom Guard"
        }
    }

    public var symbolName: String {
        switch self {
        case .caches: return "shippingbox"
        case .worktrees: return "arrow.triangle.branch"
        case .models: return "cpu"
        case .snapshots: return "clock.arrow.circlepath"
        case .tempInodes: return "flame"
        case .installers: return "arrow.down.doc"
        case .headroom: return "gauge.with.dots.needle.67percent"
        case .custom: return "shield"
        }
    }
}

public enum SentinelProfileOrigin: String, Codable, Sendable, CaseIterable, Hashable {
    case bundled
    case user
    case plugin
    case genUi = "gen_ui"
    case learnedApproved = "learned_approved"

    public var displayLabel: String {
        switch self {
        case .bundled: return "Starter"
        case .user: return "User"
        case .plugin: return "Plugin"
        case .genUi: return "AI Builder"
        case .learnedApproved: return "Learned"
        }
    }
}

// MARK: - Triggers, Guards, Actions, Budget & Generative UI Controls

public enum SentinelTriggerKind: String, Codable, Sendable, CaseIterable, Hashable {
    case indexDelta = "index_delta"
    case headroom
    case schedule
    case pathWatch = "path_watch"

    public var displayLabel: String {
        switch self {
        case .indexDelta: return "Index Delta"
        case .headroom: return "Low Headroom"
        case .schedule: return "Schedule"
        case .pathWatch: return "Path Watch"
        }
    }
}

public struct SentinelTrigger: Codable, Sendable, Equatable, Hashable {
    public var kind: SentinelTriggerKind
    public var pathGlob: String?
    public var minGrowthMB: Int64?
    public var minInodeDelta: Int64?
    /// Fires while the folder is at least this large, whether or not it grew.
    public var aboveSizeMB: Int64?
    public var windowHours: Int?
    public var headroomBelowPercent: Double?
    public var intervalMinutes: Int?

    public init(
        kind: SentinelTriggerKind,
        pathGlob: String? = nil,
        minGrowthMB: Int64? = nil,
        minInodeDelta: Int64? = nil,
        aboveSizeMB: Int64? = nil,
        windowHours: Int? = nil,
        headroomBelowPercent: Double? = nil,
        intervalMinutes: Int? = nil
    ) {
        self.kind = kind
        self.pathGlob = pathGlob
        self.minGrowthMB = minGrowthMB
        self.minInodeDelta = minInodeDelta
        self.aboveSizeMB = aboveSizeMB
        self.windowHours = windowHours
        self.headroomBelowPercent = headroomBelowPercent
        self.intervalMinutes = intervalMinutes
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case pathGlob = "path_glob"
        case minGrowthMB = "min_growth_mb"
        case minInodeDelta = "min_inode_delta"
        case aboveSizeMB = "above_size_mb"
        case windowHours = "window_hours"
        case headroomBelowPercent = "headroom_below_percent"
        case intervalMinutes = "interval_minutes"
    }
}

public struct SentinelGuards: Codable, Sendable, Equatable, Hashable {
    public var minAgeHours: Int
    public var requireGitCleanMerged: Bool
    public var requireNoOpenHandles: Bool
    public var requireOnAcPower: Bool
    public var excludeGlobs: [String]

    public init(
        minAgeHours: Int = 24,
        requireGitCleanMerged: Bool = false,
        requireNoOpenHandles: Bool = true,
        requireOnAcPower: Bool = false,
        excludeGlobs: [String] = []
    ) {
        self.minAgeHours = max(0, minAgeHours)
        self.requireGitCleanMerged = requireGitCleanMerged
        self.requireNoOpenHandles = requireNoOpenHandles
        self.requireOnAcPower = requireOnAcPower
        self.excludeGlobs = excludeGlobs
    }

    public static let `default` = SentinelGuards()

    enum CodingKeys: String, CodingKey {
        case minAgeHours = "min_age_hours"
        case requireGitCleanMerged = "require_git_clean_merged"
        case requireNoOpenHandles = "require_no_open_handles"
        case requireOnAcPower = "require_on_ac_power"
        case excludeGlobs = "exclude_globs"
    }
}

public enum SentinelActionKind: String, Codable, Sendable, CaseIterable, Hashable {
    case notifyOnly = "notify_only"
    case trashPaths = "trash_paths"
    case directUnlinkCache = "direct_unlink_cache"
    case pruneGitWorktrees = "prune_git_worktrees"
    case toolAdapter = "tool_adapter"

    public var displayLabel: String {
        switch self {
        case .notifyOnly: return "Notify Only"
        case .trashPaths: return "Move to Trash"
        case .directUnlinkCache: return "Direct Cache Unlink"
        case .pruneGitWorktrees: return "Prune Merged Worktrees"
        case .toolAdapter: return "Allowlisted Tool Adapter"
        }
    }

    public var isMutating: Bool {
        self != .notifyOnly
    }
}

extension SentinelAction {
    /// Whether this changes files in `mode`. What can't be undone needs Guarded Reclaim.
    func changesFiles(in mode: SentinelGlobalMode) -> Bool {
        switch kind {
        case .notifyOnly: false
        case .trashPaths, .directUnlinkCache: mode != .observeOnly
        case .pruneGitWorktrees, .toolAdapter: mode == .guardedReclaim
        }
    }
}

/// Strictly closed allowlist of built-in maintenance adapters. Arbitrary shell strings are forbidden.
public enum SentinelToolAdapter: String, Codable, Sendable, CaseIterable, Hashable {
    case brewCleanup = "brew_cleanup"
    case uvCache = "uv_cache"
    case npmCache = "npm_cache"
    case goModcache = "go_modcache"
    case dockerBuilderPrune = "docker_builder_prune"
    case simctlRuntimePrune = "simctl_runtime_prune"
    case simctlEraseUnused = "simctl_erase_unused"

    public var displayLabel: String {
        switch self {
        case .brewCleanup: return "Homebrew Cache Cleanup"
        case .uvCache: return "Python uv Cache Prune"
        case .npmCache: return "npm Cache Verify & Clean"
        case .goModcache: return "Go Module Cache Clean"
        case .dockerBuilderPrune: return "Docker Builder Cache Prune"
        case .simctlRuntimePrune: return "Xcode Unused SimRuntimes"
        case .simctlEraseUnused: return "Xcode Unused Simulators"
        }
    }
}

public struct SentinelAction: Codable, Sendable, Equatable, Hashable {
    public var kind: SentinelActionKind
    public var adapter: SentinelToolAdapter?

    public init(kind: SentinelActionKind = .notifyOnly, adapter: SentinelToolAdapter? = nil) {
        self.kind = kind
        self.adapter = adapter
    }
}

public struct SentinelBudget: Codable, Sendable, Equatable, Hashable {
    public static let defaultMaxBytes: Int64 = 21_474_836_480 // 20 GiB
    public static let defaultMaxFiles: Int64 = 50_000
    public static let defaultCooldownMinutes: Int = 360

    public var maxBytesPerRun: Int64
    public var maxFilesPerRun: Int64
    public var cooldownMinutes: Int

    public init(
        maxBytesPerRun: Int64 = Self.defaultMaxBytes,
        maxFilesPerRun: Int64 = Self.defaultMaxFiles,
        cooldownMinutes: Int = Self.defaultCooldownMinutes
    ) {
        self.maxBytesPerRun = max(0, maxBytesPerRun)
        self.maxFilesPerRun = max(0, maxFilesPerRun)
        self.cooldownMinutes = max(0, cooldownMinutes)
    }

    public static let `default` = SentinelBudget()

    enum CodingKeys: String, CodingKey {
        case maxBytesPerRun = "max_bytes_per_run"
        case maxFilesPerRun = "max_files_per_run"
        case cooldownMinutes = "cooldown_minutes"
    }
}

public enum SentinelConfigControlKind: String, Codable, Sendable, CaseIterable, Hashable {
    case stepper
    case toggle
    case segmented
    case chipList = "chip_list"
    case enumPicker = "enum_picker"
    case byteSizeInput = "byte_size_input"
    case pathGlobList = "path_glob_list"
}

public struct SentinelConfigField: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { keyPath }
    public var keyPath: String
    public var label: String
    public var control: SentinelConfigControlKind
    public var minValue: Double?
    public var maxValue: Double?
    public var step: Double?
    public var options: [String]?
    public var helpText: String?

    public init(
        keyPath: String,
        label: String,
        control: SentinelConfigControlKind,
        minValue: Double? = nil,
        maxValue: Double? = nil,
        step: Double? = nil,
        options: [String]? = nil,
        helpText: String? = nil
    ) {
        self.keyPath = keyPath
        self.label = label
        self.control = control
        self.minValue = minValue
        self.maxValue = maxValue
        self.step = step
        self.options = options
        self.helpText = helpText
    }

    enum CodingKeys: String, CodingKey {
        case keyPath = "key_path"
        case label
        case control
        case minValue = "min_value"
        case maxValue = "max_value"
        case step
        case options
        case helpText = "help_text"
    }
}

// MARK: - Canonical Job Profile Contract (schema_version = 1)

public struct SentinelJobProfile: Identifiable, Codable, Sendable, Equatable, Hashable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var description: String?
    public var category: SentinelCategory
    public var enabled: Bool
    public var priority: Int
    public var mode: SentinelOperatingMode
    public var origin: SentinelProfileOrigin
    public var triggers: [SentinelTrigger]
    public var guards: SentinelGuards
    public var action: SentinelAction
    public var budget: SentinelBudget
    public var configUi: [SentinelConfigField]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        id: String,
        name: String,
        description: String? = nil,
        category: SentinelCategory,
        enabled: Bool = true,
        priority: Int = 50,
        mode: SentinelOperatingMode = .observeOnly,
        origin: SentinelProfileOrigin = .user,
        triggers: [SentinelTrigger],
        guards: SentinelGuards = .default,
        action: SentinelAction = SentinelAction(kind: .notifyOnly),
        budget: SentinelBudget = .default,
        configUi: [SentinelConfigField] = []
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.enabled = enabled
        self.priority = priority
        self.mode = mode
        self.origin = origin
        self.triggers = triggers
        self.guards = guards
        self.action = action
        self.budget = budget
        self.configUi = configUi
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id
        case name
        case description
        case category
        case enabled
        case priority
        case mode
        case origin
        case triggers
        case guards
        case action
        case budget
        case configUi = "config_ui"
    }
}

// MARK: - Global Sentinel Configuration (Off by Default)

public struct SentinelConfig: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var isEnabled: Bool
    public var globalMode: SentinelGlobalMode
    public var pauseOnBattery: Bool
    public var maxSystemLoad: Double
    public var headroomPollSeconds: Int
    public var updatedAt: Date

    public static let `default` = SentinelConfig(
        schemaVersion: 1,
        isEnabled: false,
        globalMode: .observeOnly,
        pauseOnBattery: true,
        maxSystemLoad: 8.0,
        headroomPollSeconds: 60,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    public init(
        schemaVersion: Int = 1,
        isEnabled: Bool = false,
        globalMode: SentinelGlobalMode = .observeOnly,
        pauseOnBattery: Bool = true,
        maxSystemLoad: Double = 8.0,
        headroomPollSeconds: Int = 60,
        updatedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.isEnabled = isEnabled
        self.globalMode = globalMode
        self.pauseOnBattery = pauseOnBattery
        self.maxSystemLoad = max(0.5, maxSystemLoad)
        self.headroomPollSeconds = max(10, headroomPollSeconds)
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case isEnabled = "is_enabled"
        case globalMode = "global_mode"
        case pauseOnBattery = "pause_on_battery"
        case maxSystemLoad = "max_system_load"
        case headroomPollSeconds = "headroom_poll_seconds"
        case updatedAt = "updated_at"
    }
}

// MARK: - 9-Stage Pipeline & Audit Ledger Contracts

public enum SentinelPipelineStage: String, Codable, Sendable, CaseIterable, Hashable {
    case signalIntake = "signal_intake"
    case profileMatcher = "profile_matcher"
    case cooldownDedup = "cooldown_dedup"
    case safetyPolicy = "safety_policy"
    case machineMemoryKeep = "machine_memory_keep"
    case cloudStorage = "cloud_storage"
    case liveProcess = "live_process"
    case gitSafety = "git_safety"
    case budgetReceipt = "budget_receipt"

    public var stageNumber: Int {
        switch self {
        case .signalIntake: return 1
        case .profileMatcher: return 2
        case .cooldownDedup: return 3
        case .safetyPolicy: return 4
        case .machineMemoryKeep: return 5
        case .cloudStorage: return 6
        case .liveProcess: return 7
        case .gitSafety: return 8
        case .budgetReceipt: return 9
        }
    }

    public var displayLabel: String {
        switch self {
        case .signalIntake: return "Signal Intake"
        case .profileMatcher: return "Profile Matcher"
        case .cooldownDedup: return "Cooldown & Dedup"
        case .safetyPolicy: return "Safety Policy"
        case .machineMemoryKeep: return "Machine Memory Keep"
        case .cloudStorage: return "iCloud & CloudStorage"
        case .liveProcess: return "Live Process & Build"
        case .gitSafety: return "Git Safety"
        case .budgetReceipt: return "Budget & Receipt"
        }
    }
}

public struct SentinelCandidate: Codable, Sendable, Equatable, Hashable {
    public let path: String
    public let bytes: Int64
    public let fileCount: Int64
    public let inodeDelta: Int64
    public let modifiedAt: Date
    public let source: SentinelTriggerKind
    /// Nil when nothing measured this path over time, so growth is unproven.
    public let sizeHistory: SentinelSizeHistory?
    public let hasGrown: Bool

    public init(
        path: String,
        bytes: Int64,
        fileCount: Int64 = 1,
        inodeDelta: Int64 = 0,
        modifiedAt: Date = Date(),
        source: SentinelTriggerKind = .pathWatch,
        sizeHistory: SentinelSizeHistory? = nil,
        hasGrown: Bool = true
    ) {
        self.sizeHistory = sizeHistory
        self.hasGrown = hasGrown
        self.path = path
        self.bytes = max(0, bytes)
        self.fileCount = max(0, fileCount)
        self.inodeDelta = max(0, inodeDelta)
        self.modifiedAt = modifiedAt
        self.source = source
    }
}

public struct SentinelDeadLetterEntry: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let timestamp: Date
    public let profileId: String
    public let path: String
    public let stage: SentinelPipelineStage
    public let reason: String

    public init(
        id: String = "dl_\(UUID().uuidString.prefix(12).lowercased())",
        timestamp: Date = Date(),
        profileId: String,
        path: String,
        stage: SentinelPipelineStage,
        reason: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.profileId = profileId
        self.path = path
        self.stage = stage
        self.reason = reason
    }
}

public struct SentinelActionMatch: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { "\(profileId)::\(path)" }
    public let profileId: String
    public let profileName: String
    public let path: String
    public let bytes: Int64
    public let fileCount: Int64
    public let effectiveMode: SentinelGlobalMode
    public let actionKind: SentinelActionKind
    public let executed: Bool
    public let outcomeLabel: String

    public init(
        profileId: String,
        profileName: String,
        path: String,
        bytes: Int64,
        fileCount: Int64,
        effectiveMode: SentinelGlobalMode,
        actionKind: SentinelActionKind,
        executed: Bool,
        outcomeLabel: String
    ) {
        self.profileId = profileId
        self.profileName = profileName
        self.path = path
        self.bytes = max(0, bytes)
        self.fileCount = max(0, fileCount)
        self.effectiveMode = effectiveMode
        self.actionKind = actionKind
        self.executed = executed
        self.outcomeLabel = outcomeLabel
    }
}

public struct SentinelPipelineOutcome: Codable, Sendable, Equatable {
    public let runId: String
    public let timestamp: Date
    public let dryRun: Bool
    public let globalMode: SentinelGlobalMode
    public let matched: [SentinelActionMatch]
    public let deadLetters: [SentinelDeadLetterEntry]
    public let totalMatchedBytes: Int64
    public let totalReclaimedBytes: Int64
    public let totalMatchedFiles: Int64

    public init(
        runId: String,
        timestamp: Date = Date(),
        dryRun: Bool,
        globalMode: SentinelGlobalMode,
        matched: [SentinelActionMatch],
        deadLetters: [SentinelDeadLetterEntry],
        totalMatchedBytes: Int64,
        totalReclaimedBytes: Int64,
        totalMatchedFiles: Int64
    ) {
        self.runId = runId
        self.timestamp = timestamp
        self.dryRun = dryRun
        self.globalMode = globalMode
        self.matched = matched
        self.deadLetters = deadLetters
        self.totalMatchedBytes = max(0, totalMatchedBytes)
        self.totalReclaimedBytes = max(0, totalReclaimedBytes)
        self.totalMatchedFiles = max(0, totalMatchedFiles)
    }
}

public struct SentinelEventRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let timestamp: Date
    public let kind: String // "action" | "observe" | "dead_letter" | "dry_run" | "lifecycle"
    public let profileId: String
    public let path: String
    public let bytes: Int64
    public let stage: SentinelPipelineStage?
    public let detail: String

    public init(
        id: String = "ev_\(UUID().uuidString.prefix(12).lowercased())",
        timestamp: Date = Date(),
        kind: String,
        profileId: String,
        path: String,
        bytes: Int64 = 0,
        stage: SentinelPipelineStage? = nil,
        detail: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.profileId = profileId
        self.path = path
        self.bytes = max(0, bytes)
        self.stage = stage
        self.detail = detail
    }
}

// MARK: - Strict Validation Errors

public enum SentinelValidationError: Error, Equatable, Sendable, LocalizedError {
    case unsupportedSchemaVersion(Int)
    case missingRequiredField(String)
    case invalidProfileId(String)
    case forbiddenShellConstruct(String)
    case unsupportedToolAdapter(String)
    case protectedTargetPath(String)
    case invalidConfigUiKeyPath(String)
    case invalidFieldValue(String, String)
    case malformedToml(Int, String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "Unsupported Sentinel profile schema_version \(v); expected \(SentinelJobProfile.currentSchemaVersion)."
        case .missingRequiredField(let field):
            return "Missing required Sentinel profile field '\(field)'."
        case .invalidProfileId(let id):
            return "Invalid profile id '\(id)'. Use lowercase letters, digits, hyphens, or underscores."
        case .forbiddenShellConstruct(let detail):
            return "Forbidden shell or command construct rejected: \(detail)"
        case .unsupportedToolAdapter(let adapter):
            return "Unsupported tool adapter '\(adapter)'. Only allowlisted built-in adapters are permitted."
        case .protectedTargetPath(let path):
            return "Target path '\(path)' points to a protected macOS or root directory."
        case .invalidConfigUiKeyPath(let keyPath):
            return "Invalid config_ui key_path '\(keyPath)' does not bind to a supported profile field."
        case .invalidFieldValue(let field, let reason):
            return "Invalid value for '\(field)': \(reason)"
        case .malformedToml(let line, let detail):
            return "Malformed TOML at line \(line): \(detail)"
        }
    }
}
