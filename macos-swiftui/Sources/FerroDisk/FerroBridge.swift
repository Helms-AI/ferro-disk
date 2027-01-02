import AppKit
import Darwin
import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskIndexing
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import Observation
import os
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Wire Contracts for Pure-Ferro MVU Bridge (stdio_ndjson)

struct FerroIrPayloadDTO: Decodable, Sendable {
    let schemaVersion: Int
    let renderer: String
    let contractId: String
    let title: String

    enum CodingKeys: String, CodingKey {
        case renderer, title
        case schemaVersion = "schema_version"
        case contractId = "contract_id"
    }
}

struct FerroRenderEnvelopeDTO: Decodable, Sendable {
    let kind: String
    let screen: String
    let pillar: String
    let auditOk: Bool
    let ir: FerroIrPayloadDTO

    enum CodingKeys: String, CodingKey {
        case kind, screen, pillar, ir
        case auditOk = "audit_ok"
    }
}

// MARK: - Core View Models

struct VolumeStats: Codable, Sendable {
    static let unknown = VolumeStats(name: "Disk", totalBytes: 0, freeBytes: 0)
    var isKnown: Bool { totalBytes > 0 }
    let name: String
    let totalBytes: Int64
    let freeBytes: Int64
    var usedBytes: Int64 { max(0, totalBytes - freeBytes) }
    var usedFraction: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0 }
    var freeLabel: String { MangoByteFormat.format(freeBytes) }
    var totalLabel: String { MangoByteFormat.format(totalBytes) }
    var percentLabel: String { isKnown ? String(format: "%.1f%%", usedFraction * 100.0) : "—" }
}

struct AppVaultSnapshot {
    let rows: [InstalledAppRecord]
    let selected: InstalledAppRecord?
    let maxBytes: Int64
}

struct LiveProcessRow: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let cpu: Double
    let memMB: Double
    let ioMBs: Double
    let isProtected: Bool
    let path: String
    /// With the number, this tells two processes apart.
    var started: UInt64 = 0
}

struct StartupAgentCard: Identifiable, Codable, Sendable {
    /// The path of its property list.
    let id: String
    /// The label that launchd knows it by.
    let name: String
    /// The app or program behind it.
    let title: String
    let stage: String
    var enabled: Bool
    let isProtected: Bool
    let program: String
    let moment: StartupMoment
    let programIsGone: Bool
    var pid: Int?

    var isRunning: Bool { pid != nil }
}

struct AiToolCallRecord: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var name: String
    var kind: AcpToolCallKind
    var status: AcpToolCallStatus
    var argsSummary: String
}

/// Isolated observable draft updated at 40 Hz during active AI streaming so
/// historical `aiMessages` rows and surrounding chrome never re-diff or jitter.
@Observable
@MainActor
final class AiStreamingDraft {
    var isActive: Bool = false
    var providerLabel: String = ""
    var phaseLabel: String = "Connecting…"
    var visibleText: String = ""
    var thinkingText: String = ""
    var toolCalls: [AiToolCallRecord] = []
    var proposals: [AcpCleanupProposal] = []
    var actionTitle: String? = nil
    var actionTargetScreen: String? = nil
    var scrollTick: Int = 0

    func reset() {
        isActive = false
        providerLabel = ""
        phaseLabel = "Connecting…"
        visibleText = ""
        thinkingText = ""
        toolCalls = []
        proposals = []
        actionTitle = nil
        actionTargetScreen = nil
    }
}

struct AiChatMessage: Identifiable, Codable, Sendable {
    let id: UUID
    let isUser: Bool
    var text: String
    let actionTitle: String?
    let actionTargetScreen: String?
    var thinkingText: String
    var toolCalls: [AiToolCallRecord]
    var proposals: [AcpCleanupProposal]
    var isStreaming: Bool
    var providerLabel: String

    init(
        id: UUID = UUID(),
        isUser: Bool,
        text: String,
        actionTitle: String? = nil,
        actionTargetScreen: String? = nil,
        thinkingText: String = "",
        toolCalls: [AiToolCallRecord] = [],
        proposals: [AcpCleanupProposal] = [],
        isStreaming: Bool = false,
        providerLabel: String = "Ferro Core"
    ) {
        self.id = id
        self.isUser = isUser
        self.text = text
        self.actionTitle = actionTitle
        self.actionTargetScreen = actionTargetScreen
        self.thinkingText = thinkingText
        self.toolCalls = toolCalls
        self.proposals = proposals
        self.isStreaming = isStreaming
        self.providerLabel = providerLabel
    }
}

struct CleanupTargetItem: Identifiable, Codable, Sendable {
    let id: String
    let label: String
    let path: String
    let bytes: Int64
    let fileCount: Int
    var enabled: Bool
    let ruleId: String?
    let riskLabel: String?
    let ruleDescription: String?

    init(
        id: String,
        label: String,
        path: String,
        bytes: Int64,
        fileCount: Int,
        enabled: Bool,
        ruleId: String? = nil,
        riskLabel: String? = nil,
        ruleDescription: String? = nil
    ) {
        self.id = id
        self.label = label
        self.path = path
        self.bytes = bytes
        self.fileCount = fileCount
        self.enabled = enabled
        self.ruleId = ruleId
        self.riskLabel = riskLabel
        self.ruleDescription = ruleDescription
    }

    var sizeLabel: String { MangoByteFormat.format(bytes) }
}

struct SelectedStratumSummary: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let selectedBytes: Int64
    let isEnabled: Bool
}

struct ScanScopePreset: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let detail: String?
}

// MARK: - Persisted Settings Keys

private enum SettingsKey {
    static let updateIntervalMs = "ferro.updateIntervalMs"
    static let includeHiddenInScans = "ferro.includeHiddenInScans"
    static let defaultScanScope = "ferro.defaultScanScope"
    static let duplicateMinKB = "ferro.duplicateMinKB"
    static let scanConcurrency = "ferro.scanConcurrency"
    static let useBinaryUnits = "ferro.useBinaryUnits"
    static let excludedPathsText = "ferro.excludedPathsText"
    static let deletionMode = "ferro.deletionMode"
    static let aiUseLocalCli = "ferro.aiUseLocalCli"
    static let selectedAiAgentId = "ferro.selectedAiAgentId"
    static let indexedExternalVolumes = "ferro.indexedExternalVolumes"
}

// MARK: - Observable App Controller (@MainActor, Swift 6 Strict Concurrency)

@MainActor
@Observable
final class FerroAppModel {
    let performance = PagePerformance()
    private var selectedPage: String { showPreferencesSheet ? "settings" : activeScreen }
    var activeScreen: String = "storage_cleanup"
    var activePillar: String = "storage"
    let appearance: DiskAppearance?
    var theme: UiThemeStyle { appearance?.current ?? UiThemeStyle.system }
    var bridgeConnected: Bool = false
    var auditPassed: Bool = true
    var showPreferencesSheet: Bool = false
    var statusToast: String? = nil

    // MVU toggles synced with Ferro core
    var devCachesOn: Bool = true
    var sysCachesOn: Bool = true
    var logsOn: Bool = true
    var trashOn: Bool = false
    var aiMutationsOn: Bool = false
    var procTreeView: Bool = false
    var dupRule: String = "newest"

    // User-Configurable Settings (Persisted in UserDefaults)
    var updateIntervalMs: Int = FerroAppModel.loadPositiveInt(SettingsKey.updateIntervalMs, defaultValue: 200) {
        didSet { settingsWriter?.set(updateIntervalMs, forKey: SettingsKey.updateIntervalMs) }
    }
    var includeHiddenInScans: Bool = (UserDefaults.standard.object(forKey: SettingsKey.includeHiddenInScans) as? Bool) ?? true {
        didSet { settingsWriter?.set(includeHiddenInScans, forKey: SettingsKey.includeHiddenInScans) }
    }
    var defaultScanScope: String = FerroAppModel.loadNonEmptyString(SettingsKey.defaultScanScope, defaultValue: NSHomeDirectory()) {
        didSet { settingsWriter?.set(defaultScanScope, forKey: SettingsKey.defaultScanScope) }
    }
    var duplicateMinKB: Int = FerroAppModel.loadPositiveInt(SettingsKey.duplicateMinKB, defaultValue: 200) {
        didSet { settingsWriter?.set(duplicateMinKB, forKey: SettingsKey.duplicateMinKB) }
    }
    var scanConcurrency: Int = min(16, max(1, FerroAppModel.loadPositiveInt(SettingsKey.scanConcurrency, defaultValue: 6))) {
        didSet { settingsWriter?.set(scanConcurrency, forKey: SettingsKey.scanConcurrency) }
    }
    var scanPriority = ScanPriority.load(from: .standard) {
        didSet {
            guard let settingsWriter else { return }
            settingsWriter.set(scanPriority.rawValue, forKey: ScanPriority.preferenceKey)
            Task { await DiskIndexAccess.shared.setScanPriority(scanPriority) }
        }
    }
    var useBinaryUnits: Bool = UserDefaults.standard.bool(forKey: SettingsKey.useBinaryUnits) {
        didSet { settingsWriter?.set(useBinaryUnits, forKey: SettingsKey.useBinaryUnits) }
    }
    var excludedPathsText: String = UserDefaults.standard.string(forKey: SettingsKey.excludedPathsText) ?? "/System, /Volumes, .git" {
        didSet { settingsWriter?.set(excludedPathsText, forKey: SettingsKey.excludedPathsText) }
    }
    var deletionMode: String = FerroAppModel.normalizeDeletionMode(
        FerroAppModel.loadNonEmptyString(SettingsKey.deletionMode, defaultValue: "trash")
    ) {
        didSet { settingsWriter?.set(deletionMode, forKey: SettingsKey.deletionMode) }
    }
    var aiUseLocalCli: Bool = (UserDefaults.standard.object(forKey: SettingsKey.aiUseLocalCli) as? Bool) ?? true {
        didSet { settingsWriter?.set(aiUseLocalCli, forKey: SettingsKey.aiUseLocalCli) }
    }

    // Mounted Volumes & Active Scan Scopes
    var mountedVolumes: [MountedVolumeOption] = []
    var largeScanRoot: String = NSHomeDirectory()
    var duplicateScanRoot: String = NSHomeDirectory()

    // Live Data State (Populated asynchronously by LiveSystemEngine)
    var volume: VolumeStats = .unknown
    var strata: [StrataScanResult] = []
    var strataTargets: [String: [CleanupTargetItem]] = [:]
    var cleanupRuleCatalog: [CleanupRuleDescriptor] = []
    var cleanupRulesByStratum: [String: [CleanupRuleDescriptor]] = [:]
    private(set) var cleanupState: CleanupState = .idle
    private var cleanupIdentities: [String: FileIdentity] = [:]
    var isScanningStrata: Bool {
        if case .scanning = cleanupState { return true }
        return false
    }

    var sunburstRoot: String = NSHomeDirectory()
    var sunburstSlices: [FolderSlice] = []
    var isAnalyzingSunburst: Bool = false
    var sunburstWasStopped: Bool = false
    private var stagedSlices: [String: StagedSlice] = [:]
    private var stagingRevision = 0
    private var completedSunburstScope: FileScanScope?
    private(set) var isStagingSunburst = false
    private var sunburstRemovalTask: Task<Void, Never>?
    var isMovingSunburst: Bool { sunburstRemovalTask != nil }
    var stagedSunburstPaths: Dictionary<String, StagedSlice>.Keys { stagedSlices.keys }
    var sunburstRestrictedCount: Int = 0
    var sunburstBackedByLiveIndex: Bool = false

    // Real-time FSEvents Disk Index & TCC Status
    var bootIndexStats: VolumeIndexStats? = nil
    var indexServiceRegistration: SentinelServiceRegistrationStatus = .notRegistered
    var indexServiceStatus: IndexServiceStatus? = nil
    var fullDiskAccessGranted = false
    private var accessTask: Task<Bool, Never>?
    var isCheckingDiskAccess: Bool { accessTask != nil }
    var indexedExternalVolumes: Set<String> = Set(
        (UserDefaults.standard.array(forKey: SettingsKey.indexedExternalVolumes) as? [String]) ?? []
    ) {
        didSet {
            settingsWriter?.set(Array(indexedExternalVolumes).sorted(), forKey: SettingsKey.indexedExternalVolumes)
        }
    }
    private var liveListing: IndexListingRequest?
    private var liveListingTask: Task<Void, Never>?
    var liveIndexLastRefreshAt: Date = .distantPast
    @ObservationIgnored private var indexWatchdog: Task<Void, Never>?
    var terminateObserver: NSObjectProtocol? = nil

    var liveIndexStatusLabel: String {
        guard let st = bootIndexStats else { return "Starting index…" }
        if st.isBuilding {
            if st.totalDirs > 0 {
                return "Indexing · \(st.totalDirs.formatted()) dirs · \(st.totalFiles.formatted()) files"
            }
            return "Indexing boot volume…"
        }
        if let progress = st.checkProgress {
            return "Live · checking folders, \(progress.formatted(.percent.precision(.fractionLength(0)))) done"
        }
        if st.isCatchingUp { return "Catching up (\(st.totalDirs.formatted()) dirs)…" }
        if st.isWatchingLive {
            return "Live · \(st.totalDirs.formatted()) dirs · \(st.totalFiles.formatted()) files"
        }
        return "\(st.totalDirs.formatted()) dirs · \(st.totalFiles.formatted()) files"
    }

    var isAnalyzingDisk: Bool { isAnalyzingSunburst }

    var largeFiles: [LargeFileItem] = []
    var largeFileMinMB: Int = 100
    var largeFileCategory: String = "all"
    var largeScanWasStopped: Bool = false
    var selectedLargeFileId: String? = nil
    var largeScanProgress: ScanProgressSnapshot = ScanProgressSnapshot(filesChecked: 0, bytesScanned: 0, elapsedSeconds: 0, currentPath: "", isRunning: false)

    var duplicateClusters: [DuplicateCluster] = [] {
        didSet { totalDuplicateWastedBytes = duplicateClusters.reduce(0) { $0 + $1.wastedBytes } }
    }
    var isScanningDuplicates: Bool = false
    var duplicateScanWasStopped: Bool = false
    var duplicateScanProgressText: String = ""
    var selectedDuplicateClusterId: String? = nil

    private(set) var totalDuplicateWastedBytes: Int64 = 0
    private var verifiedDuplicateScope: FileScanScope?
    private(set) var largeScanFailed = false
    private(set) var duplicateScanFailed = false
    private var verifiedLargeFileScope: FileScanScope?
    private var duplicateScope: FileScanScope {
        FileScanScope(root: duplicateScanRoot, threshold: duplicateMinKB, hidden: includeHiddenInScans, exclusions: excludedPaths)
    }
    private var largeFileScope: FileScanScope {
        FileScanScope(root: largeScanRoot, threshold: largeFileMinMB, hidden: includeHiddenInScans, exclusions: excludedPaths)
    }

    private var duplicateRemovalTask: Task<Void, Never>?
    private(set) var isVerifyingRemoval = false
    var duplicatePageBusy: Bool { isRestoringDuplicates || isScanningDuplicates }
    var hasCurrentDuplicateResult: Bool { verifiedDuplicateScope == duplicateScope }

    var canRemoveDuplicates: Bool {
        !isVerifyingRemoval && !duplicatePageBusy && !duplicateScanWasStopped && verifiedDuplicateScope == duplicateScope
    }

    var largeFilesAreCurrent: Bool {
        !largeScanProgress.isRunning && !largeScanWasStopped && verifiedLargeFileScope == largeFileScope
    }

    var totalDuplicateClusterCount: Int {
        duplicateClusters.count
    }

    // Granular @Observable telemetry fields so 5 Hz CPU/waveform ticks never invalidate the process table
    var cpuPercent: Double = 0
    var coreLoads: [Double] = Array(repeating: 0.1, count: 16)
    var memUsedGB: Double = 0
    var memTotalGB: Double = 36
    var swapUsedMB: Double = 0
    var diskIoMBs: Double = 0
    var processes: [LiveProcessRow] = []
    var processSortMode: String = "cpu"
    var ioHistory: [Double] = Array(repeating: 12.0, count: 60)
    var lastTelemetryTick: Date = .distantPast
    var telemetryPaused: Bool = false

    var totalProcessCount: Int {
        processes.count
    }

    var installedApps: [InstalledAppRecord] = []
    var isScanningApps: Bool = false
    var appsScanWasStopped: Bool = false
    var appSortMode: String = "largest"

    var launchAgents: [StartupAgentCard] = []
    var isScanningStartup: Bool = false
    /// False until macOS has said which startup items are running.
    var startupStateIsKnown: Bool = false

    var healthScore: Int = 0
    var healthTiles: [HealthDiagnosticTile] = []
    var localSnapshots: [String] = []
    var ssdSmartSummary: String = ""
    var isCheckingHealth: Bool = false

    var devFootprintReport: DevFootprintReport? = nil
    var isScanningDevFootprints: Bool = false
    var isMcpDetectiveAvailable: Bool = FerroAppModel.resolveMcpServerBinaryPath() != nil
    let mcpDetectiveToolCount: Int = 21
    let mcpPlaybookCount: Int = 5
    var mcpSyncReport: HarnessMcpSyncReport? = nil
    var isSyncingMcpHarnesses: Bool = false

    // FerroDisk Sentinel ("Disk Protector") State
    var sentinelConfig: SentinelConfig = .default
    var sentinelServiceStatus: SentinelServiceRegistrationStatus = .notRegistered
    var sentinelDaemonStatus: SentinelDaemonStatus? = nil
    var sentinelProfiles: [SentinelJobProfile] = []
    var sentinelRejectedFiles: [SentinelRejectedProfileFile] = []
    var sentinelProposals: [SentinelLearnedProposal] = []
    var sentinelEvents: [SentinelEventRecord] = []
    var sentinelAnomalies: [SentinelVelocityAnomaly] = []
    var sentinelHeadroom: SentinelHeadroomStatus? = nil
    var sentinelLastSimulation: SentinelSimulationSummary? = nil
    var isSentinelSimulating: Bool = false
    var isSentinelRefreshing: Bool = false {
        didSet {
            if isSentinelRefreshing {
                performance.start(.sentinel)
            } else if sentinelPage.completedAt == nil {
                performance.end(.sentinel, .cancelled)
            } else {
                performance.complete(.sentinel, selected: selectedPage)
            }
        }
    }
    var isSentinelScanningProposals: Bool = false
    var sentinelRefreshTask: Task<Void, Never>? = nil
    var sentinelSimulationTask: Task<Void, Never>? = nil
    var sentinelProposalScanTask: Task<Void, Never>? = nil
    let sentinelProfileStore = SentinelProfileStore()
    var sentinelPage = SentinelPageState()
    var sentinelRecipes: SentinelRecipeSnapshot?
    @ObservationIgnored var sentinelPermissions = SentinelRecipePermissions()
    @ObservationIgnored var sentinelReader: SentinelPageReader?
    @ObservationIgnored lazy var sentinelObserver = Task.detached(priority: .utility) { SentinelObserver() }
    let sentinelIpcClient = SentinelIpcClient()
    let sentinelLearningEngine = SentinelLearningEngine()
    let sentinelPlaybooks = SentinelPlaybookSession(index: DiskIndexAccess.shared)

    var sentinelPendingProposalCount: Int {
        sentinelProposals.filter { $0.state == .pendingApproval }.count
    }
    private static let mcpAutoInstallVersionKey = "ferro.mcpAutoInstallVersion"
    private static let currentMcpSchemaVersion = BuildIdentity.version

    private let memoryStore = MachineMemoryStore()
    private let voicePort = VoiceProfilePort()
    private let voicePrefsStore = FerroVoicePreferencesPersistence()
    private let settingsWriter: UserDefaults?
    private let screenCache: ScreenStateCacheStore
    private let duplicateArchive: DuplicateArchive
    private var savedDuplicateTotals: SavedDuplicateTotals?
    private var displayedDuplicateScope: FileScanScope?
    private var duplicatePausedAt: Date?

    var voiceProfiles: [VoiceProfileEntry] = []
    var voicePreferences: FerroVoiceProfilePreferences = FerroVoiceProfilePreferences()
    var isLoadingVoiceProfiles: Bool = false
    var inspectedVoiceSurface: FerroVoiceSurface = .detectiveChat
    var voicePreviews: [String: VoiceProfilePreview] = [:]
    var isLoadingVoicePreview: Bool = false
    private var pendingVoicePreview: FerroVoiceSurface?
    private var activePreviewKey: String?
    private var didLoadVoiceCatalog = false
    private var cachedDirectivesBySurface: [FerroVoiceSurface: VoiceDirectivesResult] = [:]
    var screenCachedAt: [String: Date] = [:]
    var isRefreshingHistory: Bool = false
    private var refreshPolicy = ScreenRefreshPolicy()
    private var didPersistTelemetryBaseline: Bool = false
    private var sunburstRefreshSameRoot: Bool = false
    var machineMemory: MachineMemorySnapshot = .empty
    var growthHotspots: [MemoryGrowthHotspot] = []
    var learnedContextSummary: String = ""
    private var keepSuppressedPaths: [String] = []

    var history: [OperationRecord] = [] {
        didSet {
            historyDailyTotals = Self.computeDailyTotals(from: history, days: 30)
        }
    }
    var historyDailyTotals: [Int64] = Array(repeating: 0, count: 30)
    var aiMessages: [AiChatMessage] = []
    var isAiThinking: Bool = false
    var selectedAiAgent: String = UserDefaults.standard.string(forKey: SettingsKey.selectedAiAgentId) ?? "claude" {
        didSet { settingsWriter?.set(selectedAiAgent, forKey: SettingsKey.selectedAiAgentId) }
    }
    var availableAiProviders: [AcpProbedProvider] = AcpProviderCatalog.defaultProviders().map {
        AcpProbedProvider(descriptor: $0, isAvailable: $0.transport == .localTelemetry, version: $0.transport == .localTelemetry ? "Built-in" : nil)
    }
    var isProbingAiProviders: Bool = false
    var aiSessionState: String = "Ready"
    var aiTransportLabel: String = "Stream"
    var aiPlanEntries: [AcpPlanEntry] = []
    var pendingAiPermissions: [AcpPermissionRequest] = []

    private var activeAcpSession: (any AcpSessionHandle)?
    private var activeAcpSessionProviderId: String?
    private var acpEventConsumerTask: Task<Void, Never>?
    private var acpFlushTask: Task<Void, Never>?
    private var acpPacerTask: Task<Void, Never>?
    private var activeAiMessageId: UUID?
    private var pendingTextBuffer: String = ""
    private var pendingThinkingBuffer: String = ""
    private var rawStreamedText: String = ""
    private var streamPacer = AiStreamPacer()
    private var lastScrollTickTime: CFAbsoluteTime = 0
    private var aiProvidersProbedOnce: Bool = false
    let streamingDraft = AiStreamingDraft()

    var sortedFilteredApps: [InstalledAppRecord] {
        filteredApps(matching: "")
    }

    var isDryRunMode: Bool {
        Self.normalizeDeletionMode(deletionMode) == "dry_run"
    }

    var resolvedDefaultScanScope: String {
        Self.resolveScanScope(defaultScanScope)
    }

    var quickScanScopes: [ScanScopePreset] {
        Self.buildQuickScanScopes(mountedVolumes: mountedVolumes)
    }

    var effectiveScanConcurrency: Int {
        scanPriority.workerCount(limit: scanConcurrency)
    }

    var excludedPaths: [String] {
        excludedPathsText
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var isAnyScanRunning: Bool {
        isScanningStrata
            || isAnalyzingSunburst
            || largeScanProgress.isRunning
            || isScanningDuplicates
            || isScanningApps
            || isScanningStartup
            || isCheckingHealth
            || isScanningDevFootprints
            || isSentinelSimulating
            || isSentinelScanningProposals
    }

    var activeScanSummary: String {
        if largeScanProgress.isRunning { return "Scanning Large Files" }
        if isScanningDuplicates { return "Scanning Duplicates" }
        if isAnalyzingSunburst { return "Analyzing Disk" }
        if isScanningStrata { return "Scanning Caches" }
        if isScanningDevFootprints { return "Scanning Dev Footprints" }
        if isSentinelSimulating { return "Simulating Sentinel" }
        if isSentinelScanningProposals { return "Detecting Patterns" }
        if isScanningApps { return "Indexing Apps" }
        if isCheckingHealth { return "Checking Health" }
        if isScanningStartup { return "Scanning Startup" }
        return ""
    }

    var activeScreenProgress: ScreenProgressState {
        switch activeScreen {
        case "storage_cleanup":
            guard case .scanning(let progress) = cleanupState else { return .idle }
            return ScreenProgressState(isActive: true, fraction: progress > 0 ? progress : nil)
        case "storage_sunburst":
            return isAnalyzingSunburst ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "files_large":
            return largeScanProgress.isRunning ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "files_duplicates":
            return isScanningDuplicates || isRestoringDuplicates ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "system_apps":
            guard isScanningApps else { return .idle }
            if !installedApps.isEmpty {
                let sized = installedApps.filter { $0.totalBytes > 0 }.count
                let frac = Double(sized) / Double(installedApps.count)
                if frac >= 0.05 && frac <= 0.98 {
                    return ScreenProgressState(isActive: true, fraction: frac)
                }
            }
            return ScreenProgressState(isActive: true, fraction: nil)
        case "system_startup":
            return isScanningStartup ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "system_health":
            return isCheckingHealth ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "sentinel_overview", "sentinel_profiles", "sentinel_proposals", "sentinel_playbooks", "sentinel_activity":
            return (isSentinelSimulating || isSentinelRefreshing || isSentinelScanningProposals)
                || sentinelPlaybooks.isMeasuring || sentinelPlaybooks.isWriting
                ? ScreenProgressState(isActive: true, fraction: nil)
                : .idle
        case "activity_history":
            return isRefreshingHistory ? ScreenProgressState(isActive: true, fraction: nil) : .idle
        case "ai_core":
            return (isScanningDevFootprints || isProbingAiProviders || isAiThinking)
                ? ScreenProgressState(isActive: true, fraction: nil)
                : .idle
        default:
            return .idle
        }
    }

    var totalSelectedReclaimBytes: Int64 {
        strata.reduce(0) { $0 + selectedReclaimBytes(forStratum: $1.id) }
    }

    private var coreProc: Process?
    private var stdinPipe: Pipe?
    private var readerTask: Task<Void, Never>?
    private var strataTask: Task<Void, Never>?
    private var sunburstTask: Task<Void, Never>?
    private var sunburstFlushTask: Task<Void, Never>?
    private var largeScanTask: Task<Void, Never>?
    private var largeRemovalTask: Task<Void, Never>?
    private var duplicateRestoreTask: Task<Void, Never>?
    private var automaticDuplicateScan = false
    private var restoredDuplicateCache = false
    private(set) var isRestoringDuplicates = false
    private var duplicateScanTask: Task<Void, Never>?
    private var appsTask: Task<Void, Never>?
    private var appsFlushTask: Task<Void, Never>?
    private var startupTask: Task<Void, Never>?
    private var healthTask: Task<Void, Never>?
    private var devFootprintTask: Task<Void, Never>?
    private var isOpportunisticScan = false
    private var previousFootprintReport: DevFootprintReport?
    private var historyTask: Task<Void, Never>?
    var lastDryRunTask: Task<Void, Never>?
    var historyPersistenceURLOverride: URL? = nil
    private var telemetryLoopTask: Task<Void, Never>?
    private var processLoopTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var aiPromptTask: Task<Void, Never>?

    private var strataGeneration: Int = 0
    private var sunburstGeneration: Int = 0
    private var pendingSunburstSlices: [FolderSlice] = []
    private var appsGeneration: Int = 0
    private var completedAppsGeneration: Int?
    private(set) var isRemovingApp = false
    private var pendingApps = OSAllocatedUnfairLock(initialState: [String: InstalledAppRecord]())
    private var largeScanGeneration: Int = 0
    private var duplicateGeneration: Int = 0
    private var devFootprintGeneration: Int = 0
    private var completedDevFootprintGeneration: Int?

    init(screenCache: ScreenStateCacheStore = .shared, startServices: Bool = true, appearance: DiskAppearance? = nil) {
        self.appearance = appearance
        self.settingsWriter = startServices ? .standard : nil
        self.screenCache = screenCache
        self.duplicateArchive = DuplicateArchive(store: screenCache)
        self.voicePreferences = voicePrefsStore.load()
        let initialScope = Self.resolveScanScope(defaultScanScope)
        largeScanRoot = initialScope
        duplicateScanRoot = initialScope
        sunburstRoot = initialScope

        ThemeFonts.registerBundledFonts()
        guard startServices else { return }
        startFerroCore()
        bootstrapLiveData()
    }

    func navigate(_ screen: String) {
        performance.request(screen)
        if screen == "settings" {
            refreshFullDiskAccessStatus()
            showPreferencesSheet = true
            return
        }
        if activeScreen == "ai_core", screen != activeScreen { cancelOpportunisticDevScan() }
        if activeScreen == "storage_sunburst", screen != activeScreen {
            sunburstRemovalTask?.cancel()
            resetSunburstStaging()
        }
        if activeScreen == "files_large", screen != activeScreen { largeRemovalTask?.cancel() }
        if activeScreen == "files_duplicates", screen != activeScreen {
            duplicateRemovalTask?.cancel()
            if automaticDuplicateScan {
                cancelDuplicateScan()
                duplicateScanWasStopped = false
                duplicateScanProgressText = "Scan paused · Scan to refresh"
                duplicatePausedAt = Date()
            }
        }
        if activeScreen != screen {
            liveListingTask?.cancel()
            liveListing = nil
            liveIndexLastRefreshAt = .distantPast
        }
        activeScreen = screen
        activePillar = Self.pillarFor(screen)
        sendCommand(["op": "nav", "screen": screen])
        lazyLoadForScreen(screen)
    }

    // MARK: - Settings Persistence Setters & Formatting

    func setUpdateInterval(_ ms: Int) {
        let clamped = max(100, ms)
        updateIntervalMs = clamped
        showToast("Live telemetry cadence set to \(clamped >= 1000 ? "\(clamped / 1000)s" : "\(clamped) ms")")
    }

    func setIncludeHidden(_ enabled: Bool) {
        includeHiddenInScans = enabled
    }

    func setDefaultScanScope(_ scope: String) {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = trimmed.isEmpty ? NSHomeDirectory() : trimmed
        defaultScanScope = stored

        let resolved = Self.resolveScanScope(stored)
        if sunburstSlices.isEmpty && !isAnalyzingSunburst { sunburstRoot = resolved }
        if largeFiles.isEmpty && !largeScanProgress.isRunning { largeScanRoot = resolved }
        if duplicateClusters.isEmpty && !isScanningDuplicates { duplicateScanRoot = resolved }
        showToast("Default scan scope set to \(resolved == NSHomeDirectory() ? "Home (~)" : resolved)")
    }

    func setDuplicateMinKB(_ kb: Int) {
        duplicateMinKB = max(1, kb)
    }

    func setScanConcurrency(_ value: Int) {
        scanConcurrency = max(1, min(16, value))
    }

    func setUseBinaryUnits(_ enabled: Bool) {
        useBinaryUnits = enabled
    }

    func setExcludedPathsText(_ text: String) {
        let previous = Set(excludedPaths)
        excludedPathsText = text
        let added = excludedPaths.filter { !previous.contains($0) && $0.hasPrefix("/") }
        for path in added {
            let label = URL(fileURLWithPath: path).lastPathComponent
            recordMemoryDecision(path: path, label: label.isEmpty ? path : label, scope: "exclusion", approved: false, isProtected: false)
        }
    }

    func setDeletionMode(_ mode: String) {
        deletionMode = Self.normalizeDeletionMode(mode)
    }

    func setAiUseLocalCli(_ enabled: Bool) {
        aiUseLocalCli = enabled
    }

    func setAiMutations(_ enabled: Bool) {
        if aiMutationsOn != enabled {
            toggle("ai_mutations")
        }
    }

    func setAppSortMode(_ mode: String) {
        switch mode {
        case "largest", "name", "unused90":
            appSortMode = mode
        default:
            appSortMode = "largest"
        }
    }

    func setLargeFileCategory(_ category: String) {
        switch category {
        case "all", "video", "archives", "images", "models", "packages":
            largeFileCategory = category
        default:
            largeFileCategory = "all"
        }
    }

    func setProcessSortMode(_ mode: String) {
        switch mode {
        case "cpu", "mem", "io", "pid", "name":
            processSortMode = mode
        default:
            processSortMode = "cpu"
        }
    }

    @discardableResult
    func stepLargeFileSelection(delta: Int, matching query: String = "") -> String? {
        let ids = filteredLargeFiles(matching: query).map(\.id)
        let next = Self.stepSelectionId(in: ids, currentId: selectedLargeFileId, delta: delta)
        selectedLargeFileId = next
        return next
    }

    @discardableResult
    func stepLargeFileSelection(delta: Int, currentId: String?, matching query: String = "") -> String? {
        let ids = filteredLargeFiles(matching: query).map(\.id)
        let next = Self.stepSelectionId(in: ids, currentId: currentId, delta: delta)
        selectedLargeFileId = next
        return next
    }

    @discardableResult
    func stepDuplicateClusterSelection(delta: Int) -> String? {
        let ids = duplicateClusters.map(\.id)
        let next = Self.stepSelectionId(in: ids, currentId: selectedDuplicateClusterId, delta: delta)
        selectedDuplicateClusterId = next
        return next
    }

    @discardableResult
    func stepDuplicateClusterSelection(delta: Int, currentId: String?) -> String? {
        let ids = duplicateClusters.map(\.id)
        let next = Self.stepSelectionId(in: ids, currentId: currentId, delta: delta)
        selectedDuplicateClusterId = next
        return next
    }

    func keptCopyId(in cluster: DuplicateCluster) -> String? {
        Self.keptCopyId(in: cluster, rule: dupRule)
    }

    func removableCopyPaths(in cluster: DuplicateCluster) -> [String] {
        Self.removableCopyPaths(in: cluster, rule: dupRule)
    }

    func filteredLargeFiles(matching query: String = "") -> [LargeFileItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let exclusions = ScanExclusions(Self.effectiveExcludedPaths(excludedPaths, forRoot: largeScanRoot), resolvingAliases: false)
        return largeFiles.filter { item in
            if exclusions.contains(item.path) {
                return false
            }
            if !Self.matchesLargeFileCategory(item, category: largeFileCategory) {
                return false
            }
            if !q.isEmpty {
                return item.name.lowercased().contains(q)
                    || item.path.lowercased().contains(q)
                    || item.kind.lowercased().contains(q)
            }
            return true
        }
    }

    func appSnapshot(query: String, selectedID: String?) -> AppVaultSnapshot {
        let rows = filteredApps(matching: query)
        let selected = selectedID.flatMap { id in rows.first { $0.id == id } } ?? rows.first
        return AppVaultSnapshot(rows: rows, selected: selected, maxBytes: max(1, installedApps.first?.totalBytes ?? 0))
    }

    func filteredApps(matching query: String = "") -> [InstalledAppRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = q.isEmpty
            ? installedApps
            : installedApps.filter { $0.name.lowercased().contains(q) || $0.bundleId.lowercased().contains(q) }

        switch appSortMode {
        case "name":
            list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case "unused90":
            list = list.filter(\.isUnused90Days)
            list.sort { lhs, rhs in
                let lDate = lhs.lastUsed ?? .distantPast
                let rDate = rhs.lastUsed ?? .distantPast
                if lDate != rDate { return lDate < rDate }
                return lhs.totalBytes > rhs.totalBytes
            }
        default:
            break // Published batches already have descending footprint order.
        }
        return list
    }

    func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        if useBinaryUnits {
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
        }
        return MangoByteFormat.format(bytes)
    }

    func formatMB(_ mb: Double) -> String {
        guard mb.isFinite && mb > 0 else { return "0 B" }
        let clampedBytes = min(mb * 1_048_576.0, Double(Int64.max / 2))
        return formatBytes(Int64(clampedBytes.rounded()))
    }

    func pickFolder(title: String, onSelect: @escaping @MainActor (String) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = includeHiddenInScans
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }

    func switchTheme(_ id: String?) {
        appearance?.select(id)
    }

    func toggle(_ id: String) {
        switch id {
        case "dev_caches": devCachesOn.toggle()
        case "sys_caches": sysCachesOn.toggle()
        case "logs": logsOn.toggle()
        case "trash": trashOn.toggle()
        case "ai_mutations": aiMutationsOn.toggle()
        case "proc_tree_view": procTreeView.toggle()
        default: break
        }
        sendCommand(["op": "toggle", "id": id])
    }

    func isStrataEnabled(_ id: String) -> Bool {
        switch id {
        case "dev_caches": return devCachesOn
        case "sys_caches": return sysCachesOn
        case "logs": return logsOn
        case "trash": return trashOn
        default: return false
        }
    }

    func shutdown() {
        performance.cancelAll()
        strataTask?.cancel()
        sunburstTask?.cancel()
        sunburstRemovalTask?.cancel()
        sunburstFlushTask?.cancel()
        liveListingTask?.cancel()
        largeScanTask?.cancel()
        largeRemovalTask?.cancel()
        duplicateRemovalTask?.cancel()
        duplicateRestoreTask?.cancel()
        duplicateScanTask?.cancel()
        appsTask?.cancel()
        appsFlushTask?.cancel()
        startupTask?.cancel()
        healthTask?.cancel()
        accessTask?.cancel()
        devFootprintTask?.cancel()
        historyTask?.cancel()
        sentinelRefreshTask?.cancel()
        sentinelSimulationTask?.cancel()
        sentinelProposalScanTask?.cancel()
        lastDryRunTask?.cancel()
        telemetryLoopTask?.cancel()
        processLoopTask?.cancel()
        toastTask?.cancel()
        aiPromptTask?.cancel()
        acpFlushTask?.cancel()
        acpPacerTask?.cancel()
        acpEventConsumerTask?.cancel()
        streamingDraft.reset()
        if let session = activeAcpSession {
            activeAcpSession = nil
            activeAcpSessionProviderId = nil
            Task.detached { await session.close() }
        }
        sendCommand(["op": "close"])
        try? stdinPipe?.fileHandleForWriting.close()
        readerTask?.cancel()
        if let p = coreProc, p.isRunning { p.terminate() }
        coreProc = nil
    }

    // MARK: - Live Actions

    private func persistScreen<P: Codable & Sendable>(
        _ key: ScreenCacheKey<P>,
        payload: P,
        scopeKey: String? = nil
    ) {
        let now = Date()
        screenCachedAt[key.screenId] = now
        let store = screenCache
        Task.detached(priority: .utility) {
            _ = await store.save(key, payload: payload, scopeKey: scopeKey, at: now)
        }
    }

    private func persistStorageCleanupCache() {
        guard !strata.isEmpty else { return }
        let payload = StorageCleanupCachePayload(
            volume: volume,
            strata: strata,
            strataTargets: strataTargets,
            cleanupRuleCatalog: cleanupRuleCatalog,
            ticksFollowRisk: true
        )
        persistScreen(ScreenCacheRegistry.storageCleanup, payload: payload, scopeKey: volume.name)
    }

    private func persistDiskSunburstCache() {
        guard !sunburstSlices.isEmpty else { return }
        let payload = DiskSunburstCachePayload(rootPath: sunburstRoot, slices: sunburstSlices)
        persistScreen(ScreenCacheRegistry.diskSunburst, payload: payload, scopeKey: sunburstRoot)
    }

    private func persistFileRadarCache() {
        guard !largeFiles.isEmpty else { return }
        let stableProgress = ScanProgressSnapshot(
            filesChecked: largeScanProgress.filesChecked,
            bytesScanned: largeScanProgress.bytesScanned,
            elapsedSeconds: largeScanProgress.elapsedSeconds,
            currentPath: "",
            isRunning: false,
            matchingCount: largeScanProgress.matchingCount,
            matchingBytes: largeScanProgress.matchingBytes
        )
        let payload = FileRadarCachePayload(
            rootPath: largeScanRoot,
            minMB: largeFileMinMB,
            items: largeFiles,
            progress: stableProgress
        )
        persistScreen(ScreenCacheRegistry.fileRadar, payload: payload, scopeKey: largeScanRoot)
    }

    private func persistDuplicatesCache() {
        guard !duplicateClusters.isEmpty || !duplicateScanProgressText.isEmpty else { return }
        let payload = DuplicatesCachePayload(
            rootPath: duplicateScanRoot,
            minKB: duplicateMinKB,
            clusters: duplicateClusters,
            progressText: duplicateScanProgressText
        )
        guard let scope = verifiedDuplicateScope, scope == duplicateScope else { return }
        let now = Date()
        screenCachedAt["files_duplicates"] = now
        let totals = SavedDuplicateTotals(scope: scope, summary: currentDuplicateSummary)
        savedDuplicateTotals = totals
        persistScreen(ScreenCacheRegistry.duplicateTotals, payload: totals, scopeKey: scope.root)
        Task(priority: .utility) { [duplicateArchive] in
            await duplicateArchive.save(payload, scope: scope, at: now)
        }
    }

    private func persistAppVaultCache() {
        guard !installedApps.isEmpty else { return }
        let payload = AppVaultCachePayload(apps: installedApps)
        persistScreen(ScreenCacheRegistry.appVault, payload: payload)
    }

    private func persistBootTimelineCache() {
        guard !launchAgents.isEmpty else { return }
        let payload = BootTimelineCachePayload(agents: launchAgents)
        persistScreen(ScreenCacheRegistry.bootTimeline, payload: payload)
    }

    private func persistHealthMatrixCache() {
        guard !healthTiles.isEmpty else { return }
        let payload = HealthMatrixCachePayload(
            score: healthScore,
            tiles: healthTiles,
            localSnapshots: localSnapshots,
            ssdSmartSummary: ssdSmartSummary
        )
        persistScreen(ScreenCacheRegistry.healthMatrix, payload: payload)
    }

    private func persistAiStudioCache() {
        let nonStreaming = aiMessages
            .filter { !$0.isStreaming }
            .suffix(24)
            .map { $0 }
        let payload = AiStudioCachePayload(
            devFootprintReport: devFootprintReport,
            messages: Array(nonStreaming),
            transportLabel: aiTransportLabel
        )
        persistScreen(ScreenCacheRegistry.aiStudio, payload: payload)
    }

    func hydrateStartupCaches() async {
        let store = screenCache
        let cleanup = await store.load(ScreenCacheRegistry.storageCleanup)
        if let entry = cleanup, strata.isEmpty, cleanupState == .idle {
            strata = entry.payload.strata
            if strataTargets.isEmpty {
                strataTargets = entry.payload.ticksFollowRisk == true
                    ? entry.payload.strataTargets : CleanupSurvey.withoutRiskyTicks(entry.payload.strataTargets)
            }
            if cleanupRuleCatalog.isEmpty && !entry.payload.cleanupRuleCatalog.isEmpty {
                cleanupRuleCatalog = entry.payload.cleanupRuleCatalog
                cleanupRulesByStratum = Dictionary(grouping: entry.payload.cleanupRuleCatalog, by: \.stratumId)
            }
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        async let totalsTask = store.load(ScreenCacheRegistry.duplicateTotals)
        async let sunburstTask = store.load(ScreenCacheRegistry.diskSunburst)
        async let radarTask = store.load(ScreenCacheRegistry.fileRadar)
        async let appsTask = store.load(ScreenCacheRegistry.appVault)
        async let bootTask = store.load(ScreenCacheRegistry.bootTimeline)
        async let healthTask = store.load(ScreenCacheRegistry.healthMatrix)
        async let aiTask = store.load(ScreenCacheRegistry.aiStudio)
        async let telemTask = store.load(ScreenCacheRegistry.telemetryBaseline)
        async let voiceTask = store.load(ScreenCacheRegistry.voiceCatalog)

        let (sunburst, radar, apps, boot, health, ai, telem, voice) = await (
            sunburstTask, radarTask, appsTask, bootTask, healthTask, aiTask, telemTask, voiceTask
        )
        if let totals = await totalsTask, duplicateGeneration == 0 {
            savedDuplicateTotals = totals.payload
        }
        if let entry = sunburst, sunburstGeneration == 0, sunburstSlices.isEmpty, entry.payload.rootPath == sunburstRoot {
            sunburstRoot = entry.payload.rootPath
            sunburstSlices = Self.sortFolderSlices(entry.payload.slices)
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = radar, largeScanGeneration == 0, largeFiles.isEmpty, entry.payload.rootPath == largeScanRoot {
            largeScanRoot = entry.payload.rootPath
            largeFileMinMB = entry.payload.minMB
            largeFiles = entry.payload.items
            largeScanProgress = ScanProgressSnapshot(
                filesChecked: entry.payload.progress.filesChecked,
                bytesScanned: entry.payload.progress.bytesScanned,
                elapsedSeconds: entry.payload.progress.elapsedSeconds,
                currentPath: "",
                isRunning: false,
                matchingCount: entry.payload.progress.matchingCount,
                matchingBytes: entry.payload.progress.matchingBytes
            )
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = apps, appsGeneration == 0, installedApps.isEmpty {
            installedApps = Self.sortInstalledApps(entry.payload.apps)
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = boot, launchAgents.isEmpty {
            launchAgents = entry.payload.agents
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        // Older results counted a DNS tile that nothing had checked.
        if let entry = health, healthTiles.isEmpty, !entry.payload.tiles.contains(where: { $0.id == "dns" }) {
            healthScore = entry.payload.score
            healthTiles = entry.payload.tiles
            localSnapshots = entry.payload.localSnapshots
            ssdSmartSummary = entry.payload.ssdSmartSummary
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = ai {
            if devFootprintReport == nil, let cachedReport = entry.payload.devFootprintReport {
                devFootprintReport = cachedReport
            }
            if !entry.payload.transportLabel.isEmpty {
                aiTransportLabel = entry.payload.transportLabel
            }
            if aiMessages.isEmpty && !entry.payload.messages.isEmpty {
                aiMessages = entry.payload.messages.map { msg in
                    var clean = msg
                    clean.isStreaming = false
                    // A saved conversation cannot authorize actions against a new filesystem snapshot.
                    for index in clean.proposals.indices where clean.proposals[index].status == .pending {
                        clean.proposals[index].status = .blocked
                    }
                    return clean
                }
            }
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = telem {
            if entry.payload.memTotalGB > 0 && memUsedGB == 0 {
                memTotalGB = entry.payload.memTotalGB
            }
            if entry.payload.coreCount > 0 && cpuPercent == 0 {
                coreLoads = Array(repeating: 0.1, count: entry.payload.coreCount)
            }
            screenCachedAt[entry.screenId] = entry.cachedAt
        }

        if let entry = voice, voiceProfiles.isEmpty {
            voiceProfiles = entry.payload.profiles
            if let det = entry.payload.detectiveDirectives {
                cachedDirectivesBySurface[.detectiveChat] = det
            }
            if let briefs = entry.payload.briefsDirectives {
                cachedDirectivesBySurface[.auditBriefs] = briefs
            }
            screenCachedAt[entry.screenId] = entry.cachedAt
        }
    }

    // MARK: - Shared Voice Profiles (`voice-profile@0.1` via Harness SPI)

    var systemDefaultVoiceProfile: VoiceProfileEntry? {
        voiceProfiles.first(where: \.isActive) ?? voiceProfiles.first
    }

    func effectiveVoiceProfile(for surface: FerroVoiceSurface) -> VoiceProfileEntry? {
        switch voicePreferences.binding(for: surface) {
        case .disabled:
            return nil
        case .inheritSystemDefault:
            return systemDefaultVoiceProfile
        case .explicit(let providerID):
            return voiceProfiles.first(where: { $0.providerId == providerID }) ?? systemDefaultVoiceProfile
        }
    }

    func unavailableVoiceProviderID(for binding: VoiceSurfaceBinding) -> String? {
        guard case .explicit(let providerID) = binding else { return nil }
        return voiceProfiles.contains(where: { $0.providerId == providerID }) ? nil : providerID
    }

    func shortVoiceLabel(for entry: VoiceProfileEntry) -> String {
        switch entry.providerId {
        case "iso-24495-plain-english": return "ISO Plain Language"
        case "executive-bluf": return "Executive BLUF"
        case "asd-ste100": return "ASD-STE100"
        case "w3c-coga-clear": return "W3C COGA Clear"
        case "workshop-craft": return "Workshop Craft"
        default:
            let name = entry.name
            return name.count > 22 ? String(name.prefix(21)) + "…" : name
        }
    }

    var activeDetectiveVoiceLabel: String {
        guard let effective = effectiveVoiceProfile(for: .detectiveChat) else {
            return "Voice Off"
        }
        return shortVoiceLabel(for: effective)
    }

    func voicePreviewKey(surface: FerroVoiceSurface, binding: VoiceSurfaceBinding) -> String {
        "\(surface.rawValue)|\(binding.storageKey)"
    }

    func activeVoicePreview(for surface: FerroVoiceSurface) -> VoiceProfilePreview? {
        let binding = voicePreferences.binding(for: surface)
        guard binding != .disabled else { return nil }
        return voicePreviews[voicePreviewKey(surface: surface, binding: binding)]
    }

    private func persistVoiceCatalogCache() {
        guard !voiceProfiles.isEmpty else { return }
        let payload = VoiceCatalogCachePayload(
            profiles: voiceProfiles,
            detectiveDirectives: cachedDirectivesBySurface[.detectiveChat],
            briefsDirectives: cachedDirectivesBySurface[.auditBriefs]
        )
        persistScreen(ScreenCacheRegistry.voiceCatalog, payload: payload)
    }

    func openVoiceSettings() {
        if !didLoadVoiceCatalog && voiceProfiles.isEmpty {
            pendingVoicePreview = inspectedVoiceSurface
            refreshVoiceProfiles()
        } else {
            loadVoicePreview(for: inspectedVoiceSurface)
        }
    }

    func refreshVoiceProfiles() {
        guard !isLoadingVoiceProfiles else { return }
        isLoadingVoiceProfiles = true
        let port = voicePort
        let prefs = voicePreferences

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let profiles = port.listProfiles()
            let defaultId = (profiles.first(where: \.isActive) ?? profiles.first)?.providerId

            var directivesMap: [FerroVoiceSurface: VoiceDirectivesResult] = [:]
            for surface in FerroVoiceSurface.allCases {
                let binding = prefs.binding(for: surface)
                guard binding != .disabled else { continue }
                let targetId = binding.explicitProviderID ?? defaultId
                let dir = port.renderDirectives(
                    audience: surface.defaultAudience,
                    channel: surface.defaultChannel,
                    providerID: targetId
                )
                directivesMap[surface] = dir
            }

            let resolvedDirectives = directivesMap
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.voiceProfiles = profiles
                self.didLoadVoiceCatalog = true
                self.cachedDirectivesBySurface = resolvedDirectives.filter { surface, _ in
                    self.voicePreferences.binding(for: surface) == prefs.binding(for: surface)
                }
                self.voicePreviews.removeAll()
                self.isLoadingVoiceProfiles = false
                self.persistVoiceCatalogCache()
                if let surface = self.pendingVoicePreview {
                    self.pendingVoicePreview = nil
                    self.loadVoicePreview(for: surface)
                }
            }
        }
    }

    func setVoiceBinding(_ binding: VoiceSurfaceBinding, for surface: FerroVoiceSurface) {
        var updated = voicePreferences
        updated.setBinding(binding, for: surface)
        guard updated != voicePreferences else { return }
        voicePreferences = updated
        cachedDirectivesBySurface.removeValue(forKey: surface)
        voicePrefsStore.save(updated)

        if binding == .disabled {
            persistVoiceCatalogCache()
            showToast("\(surface.title) voice directives turned off")
            return
        }

        let targetName = effectiveVoiceProfile(for: surface).map { shortVoiceLabel(for: $0) } ?? "System Default"
        showToast("\(surface.title) voice set to \(targetName)")
        loadVoicePreview(for: surface, forceRefreshDirectives: true)
    }

    func resetVoicePreferencesToDefault() {
        let reset = FerroVoiceProfilePreferences()
        voicePreferences = reset
        voicePrefsStore.save(reset)
        voicePreviews.removeAll()
        pendingVoicePreview = inspectedVoiceSurface
        refreshVoiceProfiles()
        showToast("Voice profiles reset to system default")
    }

    func loadVoicePreview(for surface: FerroVoiceSurface, forceRefreshDirectives: Bool = false) {
        let binding = voicePreferences.binding(for: surface)
        guard binding != .disabled else { return }
        let key = voicePreviewKey(surface: surface, binding: binding)
        if isLoadingVoiceProfiles {
            pendingVoicePreview = surface
            return
        }
        if !forceRefreshDirectives && voicePreviews[key] != nil { return }
        if activePreviewKey == key { return }
        if isLoadingVoicePreview {
            pendingVoicePreview = surface
            return
        }
        activePreviewKey = key

        isLoadingVoicePreview = true
        let port = voicePort
        let targetProviderId = binding.explicitProviderID ?? systemDefaultVoiceProfile?.providerId
        let cached = forceRefreshDirectives ? nil : cachedDirectivesBySurface[surface]

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let directives = cached ?? port.renderDirectives(
                audience: surface.defaultAudience,
                channel: surface.defaultChannel,
                providerID: targetProviderId
            )
            let sample = port.transformText(
                surface.sampleDraft,
                audience: surface.defaultAudience,
                contentType: .summary,
                providerID: targetProviderId
            )
            let preview = VoiceProfilePreview(directives: directives, sample: sample)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.voicePreviews[key] = preview
                if self.voicePreferences.binding(for: surface) == binding {
                    self.cachedDirectivesBySurface[surface] = directives
                    self.persistVoiceCatalogCache()
                }
                self.isLoadingVoicePreview = false
                self.activePreviewKey = nil
                if let next = self.pendingVoicePreview {
                    self.pendingVoicePreview = nil
                    self.loadVoicePreview(for: next)
                }
            }
        }
    }

    private func bootstrapLiveData() {
        let store = memoryStore
        Task { [weak self] in
            let volume = await LiveSystemEngine.shared.readVolumeStats()
            if self?.volume.isKnown == false { self?.volume = volume }
        }
        Task { [weak self] in
            guard let self else { return }
            await self.hydrateStartupCaches()
            if self.cleanupState == .idle {
                self.runStrataScan()
            }
            self.refreshVoiceProfiles()
            self.syncUniversalMcpHarnesses(forceInstall: false)
            self.startLiveDiskIndex()
            async let volsTask = LiveSystemEngine.shared.listMountedVolumes()
            self.refreshHistory()
            async let memTask = store.load()
            let (vols, memSnap) = await (volsTask, memTask)
            let hotspots = await store.computeGrowthHotspots(minDeltaBytes: 100_000_000)
            let summary = await store.renderDossierSummary()
            self.mountedVolumes = Self.filterUserFacingVolumes(vols)
            self.applyMemorySnapshot(memSnap, hotspots: hotspots, summary: summary)
            if self.aiMessages.isEmpty {
                self.aiMessages = [
                    AiChatMessage(
                        isUser: false,
                        text: "Ask me to audit caches, find large files, or inspect disk activity.",
                        actionTitle: "Run Deep Scan",
                        actionTargetScreen: "storage_cleanup"
                    )
                ]
            }
        }
        startTelemetryLoop()
    }

    private func lazyLoadForScreen(_ screen: String) {
        switch screen {
        case "storage_cleanup":
            if refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 20) {
                runStrataScan()
            }
        case "storage_sunburst":
            if !isAnalyzingSunburst && !sunburstWasStopped && refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 30) {
                analyzeSunburst(at: sunburstRoot)
            }
        case "files_large":
            if !largeScanProgress.isRunning && !largeScanWasStopped && refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 60) {
                startLargeFileScan()
            }
        case "files_duplicates":
            loadDuplicatesOnDemand()
        case "system_processes":
            startTelemetryLoop()
        case "system_apps":
            if !isScanningApps && !appsScanWasStopped && refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 30) {
                scanApps()
            }
        case "system_startup":
            if !isScanningStartup && refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 20) {
                scanStartup()
            }
        case "system_health":
            if !isCheckingHealth && refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 20) {
                runHealthCheck()
            }
        case "sentinel_overview", "sentinel_profiles", "sentinel_proposals", "sentinel_playbooks", "sentinel_activity":
            refreshSentinelIfNeeded()
        case "activity_history":
            if refreshPolicy.shouldAutoRefresh(screenId: screen, cooldownSeconds: 5) {
                refreshHistory()
            }
        case "ai_core":
            if !aiProvidersProbedOnce && !isProbingAiProviders {
                probeAiProviders()
            }
            hydrateDetectiveContextIfNeeded()
        default:
            break
        }
    }

    func selectedReclaimBytes(forStratum id: String) -> Int64 {
        guard isStrataEnabled(id) else { return 0 }
        if let targets = strataTargets[id], !targets.isEmpty {
            return targets.filter(\.enabled).reduce(0) { $0 + $1.bytes }
        }
        return 0
    }

    func selectedBytes(forStratum id: String) -> Int64 {
        selectedReclaimBytes(forStratum: id)
    }

    var selectedStrataSummary: [SelectedStratumSummary] {
        strata.filter { isStrataEnabled($0.id) }.map { stratum in
            SelectedStratumSummary(
                id: stratum.id,
                title: stratum.title,
                selectedBytes: selectedReclaimBytes(forStratum: stratum.id),
                isEnabled: true
            )
        }
    }

    func ruleSummary(forStratum id: String) -> String {
        guard let rules = cleanupRulesByStratum[id], !rules.isEmpty else { return "" }
        let safeCount = rules.filter { $0.risk == .safe }.count
        let cautionCount = rules.filter { $0.risk == .caution }.count
        let tier: String
        if safeCount == rules.count {
            tier = CleanupRuleRisk.safe.displayLabel
        } else if cautionCount > 0 && safeCount == 0 {
            tier = CleanupRuleRisk.caution.displayLabel
        } else {
            tier = CleanupRuleRisk.recoverable.displayLabel
        }
        return "\(rules.count) rule\(rules.count == 1 ? "" : "s") · \(tier)"
    }

    func matchingRule(forPath path: String) -> CleanupRuleDescriptor? {
        CleanupSurvey.matchCatalogRule(forPath: path, catalog: cleanupRuleCatalog)
    }

    func toggleCleanupTarget(stratumId: String, targetId: String) {
        guard cleanupState != .applying, var list = strataTargets[stratumId],
              let idx = list.firstIndex(where: { $0.id == targetId }) else { return }
        list[idx].enabled.toggle()
        let becameEnabled = list[idx].enabled
        strataTargets[stratumId] = list
        if becameEnabled && !isStrataEnabled(stratumId) {
            toggle(stratumId)
        } else if !becameEnabled {
            let target = list[idx]
            recordMemoryDecision(
                path: target.path,
                label: target.label,
                scope: stratumId,
                approved: false,
                isProtected: SafetyGuard.isProtectedPath(target.path)
            )
        }
        persistStorageCleanupCache()
    }

    var cleanupConfirmation: CleanupConfirmation? {
        guard case .ready = cleanupState, !strata.isEmpty else { return nil }
        var paths: [String] = []
        var identities: [String: FileIdentity] = [:]
        var bytes: [String: Int64] = [:]
        for category in strata where isStrataEnabled(category.id) {
            guard let targets = strataTargets[category.id] else { return nil }
            for target in targets where target.enabled {
                guard let identity = cleanupIdentities[target.path], identities[target.path] == nil else { return nil }
                paths.append(target.path)
                identities[target.path] = identity
                bytes[target.path] = target.bytes
            }
        }
        guard !paths.isEmpty else { return nil }
        return CleanupConfirmation(
            generation: strataGeneration, volume: volume.name, dryRun: isDryRunMode,
            paths: paths, identities: identities, bytes: bytes
        )
    }

    func runStrataScan() {
        guard !isScanningStrata, cleanupState != .applying else { return }
        performance.start(.cleanup)
        let concurrency = effectiveScanConcurrency
        cleanupState = .scanning(0)
        strataTask = Task(priority: .utility) { [weak self] in
            async let volume = LiveSystemEngine.shared.readVolumeStats()
            let rules = await LiveSystemEngine.shared.loadCleanupRuleCatalog()
            do {
                let survey = try await CleanupSurvey.scan(rules: rules, maxConcurrency: concurrency) { [weak self] progress in
                    guard let self, !Task.isCancelled else { return }
                    await self.reportCleanupProgress(progress)
                }
                guard let self, !Task.isCancelled else { return }
                self.volume = await volume
                self.applyCleanupSurvey(survey)
                self.performance.complete(.cleanup, selected: self.selectedPage)
                self.cleanupRuleCatalog = rules
                self.cleanupRulesByStratum = Dictionary(grouping: rules, by: \.stratumId)
                self.persistStorageCleanupCache()
                let observations = survey.targets.values.flatMap { $0 }.prefix(40).map {
                    (path: $0.path, label: $0.label, bytes: $0.bytes)
                }
                self.recordMemoryObservations(observations, discoveredRoots: [])
            } catch {
                self?.performance.end(.cleanup, Task.isCancelled ? .cancelled : .failed)
                self?.cleanupState = .failed
            }
        }
    }

    private func reportCleanupProgress(_ progress: Double) {
        cleanupState = .scanning(progress)
    }

    func applyCleanupSurvey(_ survey: CleanupSurvey) {
        // Read choices at commit time so toggles made during a refresh survive.
        var refreshed = survey.targets
        for (id, targets) in survey.targets {
            let choices = strataTargets[id] ?? []
            refreshed[id] = targets.map { target in
                var updated = target
                updated.enabled = choices.first { $0.id == target.id }?.enabled ?? target.enabled
                return updated
            }
        }
        strataGeneration &+= 1
        strata = survey.strata
        strataTargets = refreshed
        cleanupIdentities = survey.identities
        cleanupState = .ready(skipped: survey.skippedCount)
        refreshPolicy.markRefreshed(screenId: "storage_cleanup")
    }

    func reclaimSelectedStrata(_ selection: CleanupConfirmation) {
        guard selection == cleanupConfirmation else {
            showToast("Cleanup choices changed. Review your selection again.")
            return
        }
        let previousState = cleanupState
        cleanupState = .applying
        let count = selection.paths.count
        let title = "Deep Cleanup · \(count) place\(count == 1 ? "" : "s")"
        Task { [weak self] in
            let engine = LiveSystemEngine.shared
            if selection.dryRun {
                let valid = await Task.detached(priority: .userInitiated) {
                    FileIdentity.validate(selection.paths, expected: selection.identities)
                }.value
                guard let self else { return }
                self.cleanupState = previousState
                guard valid, self.cleanupConfirmation == selection else {
                    self.cleanupState = .failed
                    return
                }
                self.recordDryRunReceipt(paths: selection.paths, title: title, scope: selection.volume, knownBytes: selection.totalBytes)
                return
            }
            guard let rec = await engine.movePathsToTrash(
                selection.paths, title: title, scope: selection.volume,
                expected: selection.identities, measuredBytes: selection.bytes
            ) else {
                self?.cleanupState = .failed
                return
            }
            async let histTask = engine.loadHistory()
            async let volTask = engine.readVolumeStats()
            let (hist, vol) = await (histTask, volTask)
            guard let self else { return }
            self.history = Self.deduplicateHistory(hist)
            self.volume = vol
            self.showToast("Moved \(rec.itemCount) of \(count) places to the Trash (\(self.formatBytes(rec.reclaimedBytes)))")
            self.cleanupState = .idle
            self.runStrataScan()
        }
    }

    func startLiveDiskIndex() {
        if indexWatchdog == nil {
            indexWatchdog = Task.detached(priority: .background) { await DiskIndexAccess.shared.monitorCPU() }
        }
        if terminateObserver == nil {
            terminateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { _ in
                // Quitting does not wait for tasks, so hold it briefly to save.
                let saved = DispatchSemaphore(value: 0)
                Task.detached(priority: .userInitiated) {
                    await DiskIndexAccess.shared.stop()
                    saved.signal()
                }
                _ = saved.wait(timeout: .now() + 2)
            }
        }
        let concurrency = effectiveScanConcurrency, priority = scanPriority, volumes = indexedVolumes
        let onStats: @Sendable (VolumeIndexStats) -> Void = { [weak self] stats in
            guard let model = self else { return }
            Task { @MainActor in
                model.handleLiveIndexStatsUpdate(stats)
            }
        }
        Task {
            await DiskIndexAccess.shared.start(volumes: volumes, priority: priority, maxConcurrency: concurrency, onStats: onStats)
        }
    }

    private var indexedVolumes: [String] { ["/"] + indexedExternalVolumes.sorted().filter { $0 != "/" } }

    func rebuildLiveIndex() {
        Task {
            do {
                try await DiskIndexAccess.shared.rebuild(volume: "/")
                showToast("Rebuilding real-time boot volume index…")
            } catch {
                showToast("Could not rebuild the index: \(error.localizedDescription)")
            }
        }
    }

    func toggleExternalVolumeIndexing(_ mountPoint: String) {
        let clean = VolumeDiskIndex.canonicalizePath(mountPoint)
        guard clean != "/" else { return }
        let name = URL(fileURLWithPath: clean).lastPathComponent
        if indexedExternalVolumes.contains(clean) {
            indexedExternalVolumes.remove(clean)
            showToast("Disabled real-time indexing for \(name)")
        } else {
            indexedExternalVolumes.insert(clean)
            showToast("Indexing \(name) in real time…")
        }
        let volumes = indexedVolumes
        Task { await DiskIndexAccess.shared.setVolumes(volumes) }
    }

    @discardableResult
    func refreshFullDiskAccessStatus() -> Task<Bool, Never> {
        if let accessTask { return accessTask }
        let task = Task { [weak self] in
            let granted = await Task.detached(priority: .utility) {
                FerroSafetyPolicy.hasFullDiskAccess()
            }.value
            self?.accessTask = nil
            if !Task.isCancelled { self?.fullDiskAccessGranted = granted }
            return granted
        }
        accessTask = task
        return task
    }

    private var currentListingScope: FileScanScope? {
        switch activeScreen {
        case "storage_sunburst" where !isAnalyzingSunburst && !sunburstWasStopped:
            return sunburstScope
        case "files_large" where !largeScanProgress.isRunning && !largeScanWasStopped:
            return largeFileScope
        default:
            return nil
        }
    }

    func handleLiveIndexStatsUpdate(_ stats: VolumeIndexStats) {
        if stats.rootPath == "/" {
            bootIndexStats = stats
            refreshSentinelAfterIndexing()
        }
        guard let scope = currentListingScope else { return }
        let volume = indexedExternalVolumes.first { scope.root == $0 || scope.root.hasPrefix($0 + "/") } ?? "/"
        guard stats.rootPath == volume else { return }
        guard !stats.isBuilding, !stats.isCatchingUp else {
            liveListingTask?.cancel()
            liveListing = nil
            if activeScreen == "files_large" { verifiedLargeFileScope = nil }
            return
        }
        let isChart = activeScreen == "storage_sunburst"
        let request = IndexListingRequest(page: activeScreen, volume: stats.volumeUUID, revision: stats.revision,
                                          generation: isChart ? sunburstGeneration : largeScanGeneration, scope: scope)
        guard liveListing != request else { return }
        liveListing = request
        liveListingTask?.cancel()
        // Coalesce bursts without dropping the final revision after a quiet period.
        let now = Date()
        let wait = max(0, 0.8 - now.timeIntervalSince(liveIndexLastRefreshAt))
        if wait == 0 { liveIndexLastRefreshAt = now }
        liveListingTask = Task { [weak self] in
            if wait > 0 {
                do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                self?.liveIndexLastRefreshAt = Date()
            }
            guard !Task.isCancelled, self?.currentListingScope == scope else { return }
            let exclusions = Self.effectiveExcludedPaths(scope.exclusions, forRoot: scope.root)
            if isChart {
                guard let listing = await DiskIndexAccess.shared.directChildren(atPath: scope.root, excludedPatterns: exclusions),
                      let self, !Task.isCancelled, self.liveListing == request,
                      self.currentListingScope == scope, self.sunburstGeneration == request.generation else { return }
                self.applySunburstListing(Self.folderSlices(listing), scope: scope)
                self.sunburstRestrictedCount = Int(listing.restrictedCount)
                self.sunburstBackedByLiveIndex = true
            } else {
                let started = ContinuousClock.now
                let minimum: Int64 = scope.threshold == 1024 ? 1_000_000_000 : MangoByteFormat.decimalMegabytes(scope.threshold)
                guard minimum >= 10_000_000, let rows = await Self.indexedRows(
                    root: scope.root, minimum: minimum, hidden: scope.hidden, exclusions: exclusions
                ), let self, !Task.isCancelled, self.liveListing == request, self.currentListingScope == scope,
                   self.largeScanGeneration == request.generation else { return }
                self.largeFiles = rows
                self.largeScanFailed = false
                self.verifiedLargeFileScope = scope
                self.largeScanProgress = Self.indexedProgress(stats: stats, items: rows, started: started)
                self.screenCachedAt["files_large"] = Date()
            }
        }
    }

    private nonisolated static func folderSlices(_ listing: IndexedDirectoryListing) -> [FolderSlice] {
        // The index has already sorted by size and name.
        listing.children.map {
            FolderSlice(id: $0.path, name: $0.name, path: $0.path, bytes: $0.bytes, isDirectory: $0.isDirectory,
                        fileCount: $0.fileCount, dirCount: $0.dirCount)
        }
    }

    private nonisolated static func indexedProgress(
        stats: VolumeIndexStats?, items: [LargeFileItem], started: ContinuousClock.Instant
    ) -> ScanProgressSnapshot {
        ScanProgressSnapshot(
            filesChecked: Int(stats?.totalFiles ?? 0), bytesScanned: stats?.totalBytes ?? 0,
            elapsedSeconds: (ContinuousClock.now - started) / .seconds(1), currentPath: "", isRunning: false,
            matchingCount: Int64(items.count), matchingBytes: items.reduce(0) { $0 + $1.bytes }
        )
    }

    private nonisolated static func indexedRows(
        root: String, minimum: Int64, hidden: Bool, exclusions: [String]
    ) async -> [LargeFileItem]? {
        guard !Task.isCancelled, let records = await DiskIndexAccess.shared.largeFiles(
            under: root, minimumBytes: minimum, includeHidden: hidden, excludedPatterns: exclusions, limit: LargeFilesHeadline.limit
        ), !Task.isCancelled else { return nil }
        return records.map {
            LargeFileItem(id: $0.path, name: $0.name, path: $0.path, bytes: $0.bytes,
                          kind: classifyLargeFileKind(name: $0.name), modified: $0.modifiedDate,
                          source: .file(inode: $0.inode, logicalBytes: nil))
        }
    }

    private nonisolated static func classifyLargeFileKind(name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "mkv", "avi", "webm", "m4v": return "Video"
        case "zip", "tar", "gz", "tgz", "7z", "rar", "dmg", "pkg", "iso", "xz": return "Archive"
        case "bin", "safetensors", "gguf", "pt", "pth", "onnx", "model", "sqlite", "db", "vmdk", "qcow2", "img": return "Data"
        case "app", "xcarchive", "dylib", "framework": return "Bundle"
        default: return "Other"
        }
    }

    func analyzeSunburst(at path: String, forceRescan: Bool = false) {
        sunburstRemovalTask?.cancel()
        resetSunburstStaging()
        completedSunburstScope = nil
        performance.start(.sunburst)
        sunburstTask?.cancel()
        sunburstFlushTask?.cancel()
        sunburstFlushTask = nil
        pendingSunburstSlices.removeAll(keepingCapacity: true)

        sunburstGeneration &+= 1
        let gen = sunburstGeneration
        let resolvedPath = Self.resolveScanScope(path)
        let concurrency = effectiveScanConcurrency
        let activeExclusions = Self.effectiveExcludedPaths(excludedPaths, forRoot: resolvedPath)

        let isSameRoot = (resolvedPath == sunburstRoot) && !sunburstSlices.isEmpty
        sunburstRoot = resolvedPath
        let scope = sunburstScope
        sunburstRefreshSameRoot = isSameRoot
        if !isSameRoot {
            sunburstSlices = []
            sunburstRestrictedCount = 0
        }
        sunburstWasStopped = false
        sunburstBackedByLiveIndex = false
        isAnalyzingSunburst = true

        // Fast path: serve immediately (< 1 ms) from unified live FSEvents directory index.
        if !forceRescan {
            performance.phase(.sunburst, .lookup)
            sunburstTask = Task { [weak self] in
                if let listing = await DiskIndexAccess.shared.directChildren(atPath: resolvedPath, excludedPatterns: activeExclusions) {
                    guard let self, !Task.isCancelled, self.sunburstGeneration == gen else { return }
                    self.sunburstGeneration &+= 1
                    self.applySunburstListing(Self.folderSlices(listing), scope: scope)
                    self.sunburstRestrictedCount = Int(listing.restrictedCount)
                    self.sunburstBackedByLiveIndex = true
                    self.sunburstRefreshSameRoot = false
                    self.sunburstWasStopped = false
                    self.isAnalyzingSunburst = false
                    self.performance.complete(.sunburst, selected: self.selectedPage)
                    self.refreshPolicy.markRefreshed(screenId: "storage_sunburst")
                    self.persistDiskSunburstCache()
                    return
                }
                guard let self, !Task.isCancelled, self.sunburstGeneration == gen else { return }
                self.runStreamingSunburstFallback(scope: scope, concurrency: concurrency, activeExclusions: activeExclusions, gen: gen)
            }
            return
        }

        runStreamingSunburstFallback(scope: scope, concurrency: concurrency, activeExclusions: activeExclusions, gen: gen)
    }

    private func runStreamingSunburstFallback(
        scope: FileScanScope,
        concurrency: Int,
        activeExclusions: [String],
        gen: Int
    ) {
        performance.phase(.sunburst, .walk)
        let onSlice: @Sendable (FolderSlice) -> Void = { [weak self] slice in
            guard let model = self else { return }
            Task { @MainActor in
                guard model.sunburstGeneration == gen else { return }
                model.enqueueSunburstSlice(slice, generation: gen)
            }
        }

        sunburstTask = Task { [weak self] in
            let rawSlices = await LiveSystemEngine.shared.analyzeDirectoryStreaming(
                atPath: scope.root,
                maxConcurrency: concurrency,
                excludedPatterns: activeExclusions,
                onSlice: onSlice
            )
            guard let self, !Task.isCancelled, self.sunburstGeneration == gen else { return }
            self.sunburstGeneration &+= 1
            self.sunburstFlushTask?.cancel()
            self.sunburstFlushTask = nil
            self.pendingSunburstSlices.removeAll()
            self.applySunburstListing(Self.sortFolderSlices(rawSlices), scope: scope)
            self.sunburstRefreshSameRoot = false
            self.sunburstWasStopped = false
            self.isAnalyzingSunburst = false
            self.performance.complete(.sunburst, selected: self.selectedPage)
            self.refreshPolicy.markRefreshed(screenId: "storage_sunburst")
            self.persistDiskSunburstCache()
            let observations = self.sunburstSlices.prefix(20).map { (path: $0.path, label: $0.name, bytes: $0.bytes) }
            self.recordMemoryObservations(Array(observations), discoveredRoots: [])
        }
    }

    func stopSunburstAnalysis() {
        guard isAnalyzingSunburst || sunburstTask != nil else { return }
        resetSunburstStaging()
        completedSunburstScope = nil
        performance.end(.sunburst, .cancelled)
        let currentGen = sunburstGeneration
        sunburstTask?.cancel()
        sunburstTask = nil
        sunburstFlushTask?.cancel()
        sunburstFlushTask = nil
        flushPendingSunburstSlices(generation: currentGen)
        pendingSunburstSlices.removeAll()
        sunburstGeneration &+= 1
        sunburstRefreshSameRoot = false
        sunburstWasStopped = true
        isAnalyzingSunburst = false
    }

    private func enqueueSunburstSlice(_ slice: FolderSlice, generation: Int) {
        pendingSunburstSlices.append(slice)
        if sunburstSlices.isEmpty {
            flushPendingSunburstSlices(generation: generation)
        } else if sunburstFlushTask == nil {
            sunburstFlushTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard let self else { return }
                self.sunburstFlushTask = nil
                self.flushPendingSunburstSlices(generation: generation)
            }
        }
    }

    private func flushPendingSunburstSlices(generation: Int) {
        guard sunburstGeneration == generation, !pendingSunburstSlices.isEmpty else { return }
        var byId = Dictionary(uniqueKeysWithValues: sunburstSlices.map { ($0.id, $0) })
        for slice in pendingSunburstSlices {
            byId[slice.id] = slice
        }
        pendingSunburstSlices.removeAll(keepingCapacity: true)
        sunburstSlices = Self.sortFolderSlices(Array(byId.values))
    }

    var sunburstScope: FileScanScope {
        FileScanScope(root: sunburstRoot, threshold: 0, hidden: includeHiddenInScans, exclusions: excludedPaths)
    }

    var canStageSunburst: Bool {
        activeScreen == "storage_sunburst" && !isAnalyzingSunburst && !sunburstWasStopped &&
            !isStagingSunburst && !isMovingSunburst && completedSunburstScope == sunburstScope
    }

    private func resetSunburstStaging() {
        stagingRevision &+= 1
        stagedSlices.removeAll()
    }

    func applySunburstListing(_ rows: [FolderSlice], scope: FileScanScope) {
        if completedSunburstScope != scope || !stagedSlices.values.allSatisfy({ rows.prefix(8).contains($0.slice) }) {
            resetSunburstStaging()
        }
        completedSunburstScope = scope
        sunburstSlices = rows
    }

    func toggleSunburstStage(_ slice: FolderSlice) async {
        guard canStageSunburst, sunburstSlices.prefix(8).contains(slice) else { return }
        stagingRevision &+= 1
        if stagedSlices.removeValue(forKey: slice.path) != nil { return }
        let revision = stagingRevision
        let scope = sunburstScope
        isStagingSunburst = true
        let target = await StagedSlice.verify(slice, under: scope.root)
        isStagingSunburst = false
        guard !Task.isCancelled, revision == stagingRevision, canStageSunburst,
              scope == sunburstScope, sunburstSlices.prefix(8).contains(slice) else { return }
        guard let target else {
            showToast("Protected, unavailable or changed. Rescan before staging.")
            return
        }
        stagedSlices[slice.path] = target
    }

    var sunburstConfirmation: SunburstRemoval? {
        guard canStageSunburst, !stagedSlices.isEmpty,
              stagedSlices.values.allSatisfy({ sunburstSlices.prefix(8).contains($0.slice) }) else { return nil }
        return SunburstRemoval(scope: sunburstScope, generation: sunburstGeneration,
                               revision: stagingRevision, preview: isDryRunMode, targets: stagedSlices)
    }

    func trashStagedSunburst(_ plan: SunburstRemoval) {
        guard plan == sunburstConfirmation else {
            showToast("Selection changed. Review the staged items again.")
            return
        }
        let paths = plan.paths
        let root = plan.scope.root
        let title = "Disk Sunburst · \(paths.count) staged item\(paths.count == 1 ? "" : "s")"
        if plan.preview {
            recordDryRunReceipt(paths: paths, title: title, scope: root, knownBytes: plan.measuredBytes.values.reduce(0, +))
            return
        }
        sunburstRemovalTask = Task { [weak self] in
            let rec = await LiveSystemEngine.shared.movePathsToTrash(
                paths, title: title, scope: root, expected: plan.identities, measuredBytes: plan.measuredBytes
            )
            guard let self else { return }
            self.sunburstRemovalTask = nil
            if rec != nil { self.refreshHistory() }
            guard !Task.isCancelled, self.sunburstGeneration == plan.generation, self.sunburstScope == plan.scope else { return }
            self.resetSunburstStaging()
            if let rec {
                self.showToast("Moved \(rec.itemCount) of \(paths.count) staged items to Trash")
            } else {
                self.showToast("Staged items changed. Review the new scan.")
            }
            self.analyzeSunburst(at: root)
            self.volume = await LiveSystemEngine.shared.readVolumeStats()
        }
    }

    func startLargeFileScan(root: String? = nil) {
        performance.start(.largeFiles)
        largeRemovalTask?.cancel()
        largeScanTask?.cancel()
        largeScanGeneration &+= 1
        let gen = largeScanGeneration

        let targetRoot = Self.resolveScanScope(root ?? largeScanRoot)
        let isSameScope = (targetRoot == largeScanRoot) && !largeFiles.isEmpty
        largeScanRoot = targetRoot
        let minBytes: Int64 = (largeFileMinMB == 1024) ? 1_000_000_000 : MangoByteFormat.decimalMegabytes(largeFileMinMB)
        let scanScope = largeFileScope
        verifiedLargeFileScope = nil
        let workers = effectiveScanConcurrency
        let incHidden = includeHiddenInScans
        let activeExclusions = Self.effectiveExcludedPaths(excludedPaths, forRoot: targetRoot)
        let latestProgressLock = OSAllocatedUnfairLock<ScanProgressSnapshot?>(initialState: nil)

        if !isSameScope {
            largeFiles = []
            selectedLargeFileId = nil
        }
        largeScanWasStopped = false
        largeScanFailed = false
        largeScanProgress = ScanProgressSnapshot(
            filesChecked: 0,
            bytesScanned: 0,
            elapsedSeconds: 0,
            currentPath: targetRoot,
            isRunning: true,
            matchingCount: isSameScope ? largeScanProgress.matchingCount : 0,
            matchingBytes: isSameScope ? largeScanProgress.matchingBytes : 0
        )

        let onProgress: @Sendable (ScanProgressSnapshot, [LargeFileItem]) -> Void = { [weak self] snap, top in
            let reconciled = Self.reconcileLargeScanProgress(snap, items: top, isRunning: snap.isRunning)
            latestProgressLock.withLock { current in
                if let existing = current,
                   existing.isRunning == reconciled.isRunning,
                   existing.filesChecked > reconciled.filesChecked {
                    return
                }
                current = reconciled
            }
            guard let model = self else { return }
            Task { @MainActor in
                guard model.largeScanGeneration == gen else { return }
                if reconciled.isRunning && reconciled.filesChecked < model.largeScanProgress.filesChecked {
                    return
                }
                model.largeScanProgress = reconciled
                if !top.isEmpty || !isSameScope {
                    model.largeFiles = top
                }
            }
        }

        largeScanTask = Task { [weak self] in
            let started = ContinuousClock.now
            guard let directory = await ScanDirectory.read(targetRoot) else {
                self?.failLargeScan(generation: gen)
                return
            }
            if minBytes >= 10_000_000 { self?.performance.phase(.largeFiles, .lookup) }
            if minBytes >= 10_000_000,
               let mapped = await Self.indexedRows(
                root: targetRoot, minimum: minBytes, hidden: incHidden, exclusions: activeExclusions
               ) {
                guard let self, !Task.isCancelled, self.largeScanGeneration == gen else { return }
                let idxStats = await DiskIndexAccess.shared.stats(containing: targetRoot)
                guard await ScanDirectory.read(targetRoot) == directory else {
                    self.failLargeScan(generation: gen)
                    return
                }
                guard !Task.isCancelled, self.largeScanGeneration == gen else { return }
                self.largeScanGeneration &+= 1
                self.largeScanTask = nil
                self.largeScanWasStopped = false
                self.largeFiles = mapped
                self.largeScanProgress = Self.indexedProgress(stats: idxStats, items: mapped, started: started)
                if let idxStats, !idxStats.isBuilding && !idxStats.isCatchingUp {
                    self.verifiedLargeFileScope = scanScope
                    self.refreshPolicy.markRefreshed(screenId: "files_large")
                }
                self.performance.complete(.largeFiles, selected: self.selectedPage)
                self.persistFileRadarCache()
                return
            }

            self?.performance.phase(.largeFiles, .walk)
            let finalItems = await LiveSystemEngine.shared.scanLargeFiles(
                rootPath: targetRoot,
                minBytes: minBytes,
                includeHidden: incHidden,
                excludedPatterns: activeExclusions,
                maxConcurrency: workers,
                onProgress: onProgress
            )
            guard await ScanDirectory.read(targetRoot) == directory else {
                self?.failLargeScan(generation: gen)
                return
            }
            let capturedSnap = latestProgressLock.withLock { $0 }
            guard let self, !Task.isCancelled, self.largeScanGeneration == gen else { return }
            // Advance generation as we commit final state so trailing queued onProgress tasks cannot overwrite it.
            self.largeScanGeneration &+= 1
            self.largeScanTask = nil
            self.largeScanWasStopped = false
            self.verifiedLargeFileScope = scanScope
            self.largeFiles = finalItems
            let baseSnap = capturedSnap ?? self.largeScanProgress
            self.largeScanProgress = Self.reconcileLargeScanProgress(
                baseSnap,
                items: finalItems,
                currentPath: "",
                isRunning: false
            )
            self.performance.complete(.largeFiles, selected: self.selectedPage)
            self.refreshPolicy.markRefreshed(screenId: "files_large")
            self.persistFileRadarCache()
        }
    }

    private func failLargeScan(generation: Int) {
        guard generation == largeScanGeneration, !Task.isCancelled else { return }
        performance.end(.largeFiles, .failed)
        largeScanGeneration &+= 1
        largeScanTask = nil
        largeScanFailed = true
        largeScanProgress = Self.reconcileLargeScanProgress(largeScanProgress, items: largeFiles, isRunning: false)
    }

    func stopLargeFileScan() {
        guard largeScanProgress.isRunning || largeScanTask != nil else { return }
        performance.end(.largeFiles, .cancelled)
        largeScanTask?.cancel()
        largeScanTask = nil
        largeScanGeneration &+= 1
        largeScanWasStopped = true
        largeScanProgress = Self.reconcileLargeScanProgress(
            largeScanProgress,
            items: largeFiles,
            currentPath: "",
            isRunning: false
        )
        persistFileRadarCache()
    }

    func largeFileRequest(for item: LargeFileItem?) -> LargeFileRequest? {
        guard activeScreen == "files_large", largeFilesAreCurrent, largeRemovalTask == nil, let item else { return nil }
        return LargeFileRequest(item: item, generation: largeScanGeneration, scope: largeFileScope, preview: isDryRunMode)
    }

    func canConfirmLargeFileRemoval(_ plan: LargeFileRemoval) -> Bool {
        largeFileRequest(for: plan.request.item) == plan.request && largeFiles.contains(plan.request.item)
    }

    func trashSinglePath(_ plan: LargeFileRemoval) {
        guard canConfirmLargeFileRemoval(plan) else {
            showToast("Selection changed. Review the file again.")
            return
        }
        let item = plan.request.item
        let path = item.path
        let generation = plan.request.generation
        let title = "Large File Cleanup · \(item.name)"
        let parentScope = (path as NSString).deletingLastPathComponent
        if plan.request.preview {
            recordDryRunReceipt(paths: [path], title: title, scope: parentScope, knownBytes: item.bytes)
            return
        }
        largeRemovalTask = Task { [weak self] in
            defer { self?.largeRemovalTask = nil }
            guard !Task.isCancelled, self?.activeScreen == "files_large", self?.isDryRunMode == false,
                  self?.largeScanGeneration == generation, self?.largeFilesAreCurrent == true,
                  self?.largeFiles.contains(item) == true,
                  let rec = await LiveSystemEngine.shared.movePathsToTrash(
                    [path], title: title, scope: parentScope, expected: [path: plan.identity],
                    measuredBytes: [path: item.bytes]
                  ), rec.itemCount == 1 else {
                self?.showToast("File changed or unavailable. Scan again.")
                return
            }
            async let histTask = LiveSystemEngine.shared.loadHistory()
            async let volTask = LiveSystemEngine.shared.readVolumeStats()
            let (hist, vol) = await (histTask, volTask)
            guard let self else { return }
            self.history = Self.deduplicateHistory(hist)
            self.volume = vol
            guard self.largeScanGeneration == generation else { return }
            let removedBytes = self.largeFiles.first(where: { $0.path == path })?.bytes ?? 0
            let hadItem = self.largeFiles.contains { $0.path == path }
            self.largeFiles.removeAll { $0.path == path }
            if hadItem {
                let remainingBytes = self.largeFiles.reduce(0 as Int64) { $0 + $1.bytes }
                let nextCount = self.largeFiles.isEmpty ? 0 : max(Int64(self.largeFiles.count), self.largeScanProgress.matchingCount - 1)
                let nextBytes = self.largeFiles.isEmpty ? 0 : max(remainingBytes, self.largeScanProgress.matchingBytes - removedBytes)
                self.largeScanProgress = ScanProgressSnapshot(
                    filesChecked: self.largeScanProgress.filesChecked,
                    bytesScanned: self.largeScanProgress.bytesScanned,
                    elapsedSeconds: self.largeScanProgress.elapsedSeconds,
                    currentPath: self.largeScanProgress.isRunning ? self.largeScanProgress.currentPath : "",
                    isRunning: self.largeScanProgress.isRunning,
                    matchingCount: nextCount,
                    matchingBytes: nextBytes
                )
                self.refreshPolicy.markRefreshed(screenId: "files_large")
                self.persistFileRadarCache()
            }
            self.showToast("Moved to Trash (\(self.formatBytes(rec.reclaimedBytes)))")
        }
    }

    var currentDuplicateSummary: DossierDuplicateSummary {
        if !hasCurrentDuplicateResult, let savedDuplicateTotals, savedDuplicateTotals.scope == duplicateScope {
            return savedDuplicateTotals.summary
        }
        return DossierDuplicateSummary(
            clusterCount: duplicateClusters.count, wastedBytes: totalDuplicateWastedBytes,
            topClusterName: duplicateClusters.first?.name
        )
    }

    func savedDuplicateGroup(_ group: DuplicateCluster) async -> DuplicateCluster? {
        guard group.savedCopyCount != nil, !Task.isCancelled else { return nil }
        return await duplicateArchive.detail(for: group)
    }

    private func loadDuplicatesOnDemand() {
        guard !isScanningDuplicates, !isRestoringDuplicates, !duplicateScanWasStopped,
              refreshPolicy.shouldAutoRefresh(screenId: "files_duplicates", cooldownSeconds: 60) else { return }
        if let duplicatePausedAt, Date().timeIntervalSince(duplicatePausedAt) < 60 { return }
        if restoredDuplicateCache {
            startDuplicateScan(automatic: true)
            return
        }
        isRestoringDuplicates = true
        let generation = duplicateGeneration
        let store = screenCache
        let scope = duplicateScope
        duplicateRestoreTask = Task { [weak self, duplicateArchive] in
            var entry = await duplicateArchive.load(scope: scope)
            if entry == nil, !Task.isCancelled, self?.savedDuplicateTotals == nil {
                // Older caches contain a single payload. Only read it on the first visit.
                entry = await store.load(ScreenCacheRegistry.duplicates)
            }
            guard !Task.isCancelled, let self, self.duplicateGeneration == generation else { return }
            self.duplicateRestoreTask = nil
            self.isRestoringDuplicates = false
            self.restoredDuplicateCache = true
            if let entry, entry.payload.rootPath == scope.root, entry.payload.minKB == scope.threshold,
               self.duplicateScope == scope, self.duplicateClusters.isEmpty {
                self.displayedDuplicateScope = scope
                self.duplicateClusters = entry.payload.clusters
                self.selectedDuplicateClusterId = entry.payload.clusters.first?.id
                self.screenCachedAt[entry.screenId] = entry.cachedAt
            }
            if self.activeScreen == "files_duplicates" { self.startDuplicateScan(automatic: true) }
        }
    }

    func startDuplicateScan(root: String? = nil, automatic: Bool = false) {
        performance.start(.duplicates)
        duplicateRestoreTask?.cancel()
        duplicateRestoreTask = nil
        isRestoringDuplicates = false
        restoredDuplicateCache = true
        duplicateRemovalTask?.cancel()
        automaticDuplicateScan = automatic
        duplicateScanTask?.cancel()
        duplicateGeneration &+= 1
        let gen = duplicateGeneration

        let targetRoot = Self.resolveScanScope(root ?? duplicateScanRoot)
        duplicatePausedAt = nil
        duplicateScanRoot = targetRoot
        let minBytes = Int64(max(1, duplicateMinKB)) * 1024
        let scanScope = duplicateScope
        verifiedDuplicateScope = nil
        let activeExclusions = Self.effectiveExcludedPaths(excludedPaths, forRoot: targetRoot)
        let workers = effectiveScanConcurrency
        let incHidden = includeHiddenInScans

        if displayedDuplicateScope != scanScope {
            duplicateClusters = []
            selectedDuplicateClusterId = nil
        }
        duplicateScanWasStopped = false
        duplicateScanFailed = false
        isScanningDuplicates = true
        duplicateScanProgressText = "Indexing files…"

        let onProgress: @Sendable (Int, String) -> Void = { [weak self] count, detail in
            guard let model = self else { return }
            Task { @MainActor in
                guard model.duplicateGeneration == gen else { return }
                model.duplicateScanProgressText = Self.formatDuplicateProgress(count: count, detail: detail)
            }
        }

        let onPreview: @Sendable ([DuplicateCluster]) -> Void = { [weak self] groups in
            Task { @MainActor in
                guard let self, self.duplicateGeneration == gen, self.duplicateScope == scanScope,
                      self.duplicateClusters.isEmpty, !groups.isEmpty else { return }
                self.displayedDuplicateScope = scanScope
                self.duplicateClusters = groups
                self.selectedDuplicateClusterId = groups.first?.id
            }
        }

        duplicateScanTask = Task { [weak self] in
            guard let directory = await ScanDirectory.read(targetRoot) else {
                self?.failDuplicateScan(generation: gen)
                return
            }
            let clusters: [DuplicateCluster]
            if minBytes >= 1_000_000 { self?.performance.phase(.duplicates, .lookup) }
            if minBytes >= 1_000_000,
               let stats = await DiskIndexAccess.shared.stats(containing: targetRoot),
               !stats.isBuilding, !stats.isCatchingUp,
               let indexedBuckets = await DiskIndexAccess.shared.duplicateSizeBuckets(
                   under: targetRoot,
                   minimumBytes: minBytes,
                   includeHidden: incHidden,
                   excludedPatterns: activeExclusions
               ) {
                self?.performance.phase(.duplicates, .compare)
                clusters = await LiveSystemEngine.shared.scanDuplicatesFromIndexedBuckets(
                    buckets: indexedBuckets,
                    maxConcurrency: workers,
                    onPreview: onPreview,
                    onProgress: onProgress
                )
            } else {
                self?.performance.phase(.duplicates, .walk)
                clusters = await LiveSystemEngine.shared.scanDuplicatesStreaming(
                    rootPath: targetRoot,
                    minBytes: minBytes,
                    includeHidden: incHidden,
                    excludedPatterns: activeExclusions,
                    maxConcurrency: workers,
                    onPreview: onPreview,
                    onProgress: onProgress
                )
            }
            guard await ScanDirectory.read(targetRoot) == directory else {
                self?.failDuplicateScan(generation: gen)
                return
            }
            guard !Task.isCancelled else { return }
            let sortedClusters = await Task.detached(priority: .utility) { Self.sortDuplicateClusters(clusters) }.value
            guard let self, !Task.isCancelled, self.duplicateGeneration == gen else { return }
            // Advance generation as final state commits so trailing queued progress callbacks cannot mutate state.
            self.duplicateGeneration &+= 1
            self.duplicateScanTask = nil
            self.duplicateScanWasStopped = false
            self.displayedDuplicateScope = scanScope
            self.verifiedDuplicateScope = scanScope
            self.duplicateClusters = sortedClusters
            if let currentId = self.selectedDuplicateClusterId,
               !sortedClusters.contains(where: { $0.id == currentId }) {
                self.selectedDuplicateClusterId = sortedClusters.first?.id
            } else if self.selectedDuplicateClusterId == nil {
                self.selectedDuplicateClusterId = sortedClusters.first?.id
            }
            self.isScanningDuplicates = false
            self.performance.complete(.duplicates, selected: self.selectedPage)
            self.automaticDuplicateScan = false
            if sortedClusters.isEmpty {
                self.duplicateScanProgressText = "No duplicates found ≥ \(self.formatBytes(minBytes))"
            } else {
                let totalWasted = self.totalDuplicateWastedBytes
                self.duplicateScanProgressText = "\(sortedClusters.count) clusters · \(self.formatBytes(totalWasted)) reclaimable"
            }
            self.refreshPolicy.markRefreshed(screenId: "files_duplicates")
            self.persistDuplicatesCache()
        }
    }

    private func failDuplicateScan(generation: Int) {
        guard generation == duplicateGeneration, !Task.isCancelled else { return }
        performance.end(.duplicates, .failed)
        duplicateGeneration &+= 1
        duplicateScanTask = nil
        isScanningDuplicates = false
        automaticDuplicateScan = false
        duplicateScanFailed = true
        duplicateScanProgressText = "Folder unavailable. Check access and scan again."
    }

    func cancelDuplicateScan() {
        guard isScanningDuplicates || isRestoringDuplicates || duplicateScanTask != nil else { return }
        performance.end(.duplicates, .cancelled)
        duplicateRestoreTask?.cancel()
        duplicateRestoreTask = nil
        isRestoringDuplicates = false
        automaticDuplicateScan = false
        duplicateScanTask?.cancel()
        duplicateScanTask = nil
        duplicateGeneration &+= 1
        duplicateScanWasStopped = true
        isScanningDuplicates = false
        duplicateScanProgressText = "Scan stopped"
    }

    func stopDuplicateScan() {
        cancelDuplicateScan()
    }

    func duplicateRemoval(for group: DuplicateCluster) -> DuplicateRemoval? {
        guard activeScreen == "files_duplicates", canRemoveDuplicates, group.copies.count > 1,
              let keeperID = keptCopyId(in: group),
              let keeper = group.copies.first(where: { $0.id == keeperID }) else { return nil }
        return DuplicateRemoval(group: group, keeper: keeper, generation: duplicateGeneration,
                                scope: duplicateScope, rule: dupRule, preview: isDryRunMode)
    }

    func confirmDuplicateRemoval(_ plan: DuplicateRemoval) {
        guard activeScreen == "files_duplicates", selectedDuplicateClusterId == plan.group.id,
              canRemoveDuplicates, plan.generation == duplicateGeneration, plan.rule == dupRule,
              plan.scope == duplicateScope, plan.preview == isDryRunMode,
              let current = duplicateClusters.first(where: { $0.id == plan.group.id }),
              current.copies == plan.group.copies, keptCopyId(in: current) == plan.keeper.id else {
            showToast("Selection changed. Review the current group.")
            return
        }
        let paths = plan.removals
        let title = "Duplicate Cleanup · \(current.name)"
        if plan.preview {
            recordDryRunReceipt(paths: paths, title: title, scope: plan.scope.root, knownBytes: current.wastedBytes)
            return
        }
        isVerifyingRemoval = true
        duplicateRemovalTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isVerifyingRemoval = false
                self.duplicateRemovalTask = nil
            }
            let expected = await LiveSystemEngine.shared.verifyDuplicateCopies(current)
            guard !Task.isCancelled else { return }
            guard let expected, self.duplicateGeneration == plan.generation, self.duplicateScope == plan.scope,
                  self.selectedDuplicateClusterId == plan.group.id, self.dupRule == plan.rule, !self.isDryRunMode,
                  let result = await LiveSystemEngine.shared.movePathsToTrash(
                    paths, title: title, scope: plan.scope.root, expected: expected, keeper: plan.keeper.path
                  ) else {
                self.verifiedDuplicateScope = nil
                self.showToast("Group changed or unavailable. Scan again.")
                return
            }
            self.refreshHistory()
            self.volume = await LiveSystemEngine.shared.readVolumeStats()
            self.showToast("Moved \(result.itemCount) of \(paths.count) copies to Trash")
            guard self.duplicateGeneration == plan.generation else { return }
            self.verifiedDuplicateScope = nil
            self.duplicateRemovalTask = nil
            if self.activeScreen == "files_duplicates" { self.startDuplicateScan() }
        }
    }

    func scanApps() {
        guard !isRemovingApp else { return }
        performance.start(.apps)
        appsTask?.cancel()
        appsFlushTask?.cancel()
        appsFlushTask = nil
        let pending = OSAllocatedUnfairLock(initialState: [String: InstalledAppRecord]())
        pendingApps = pending

        appsGeneration &+= 1
        let gen = appsGeneration
        appsScanWasStopped = false
        isScanningApps = true

        let onApp: @Sendable (InstalledAppRecord) -> Void = { [weak self] app in
            // Only the first producer in a batch schedules work on the main actor.
            let first = pending.withLock { batch in
                let first = batch.isEmpty
                if app.totalBytes > 0 || batch[app.id] == nil { batch[app.id] = app }
                return first
            }
            guard first else { return }
            Task { @MainActor [weak self] in
                guard let self, self.appsGeneration == gen else { return }
                self.scheduleAppBatch(generation: gen)
            }
        }

        appsTask = Task { [weak self] in
            let finalApps = await LiveSystemEngine.shared.scanInstalledAppsStreaming(onApp: onApp)
            guard let self, !Task.isCancelled, self.appsGeneration == gen else { return }
            self.applyCompletedAppIndex(finalApps)
            self.performance.complete(.apps, selected: self.selectedPage)
            self.refreshPolicy.markRefreshed(screenId: "system_apps")
            self.persistAppVaultCache()
        }
    }

    func applyCompletedAppIndex(_ records: [InstalledAppRecord]) {
        appsGeneration &+= 1
        completedAppsGeneration = appsGeneration
        appsTask = nil
        appsFlushTask?.cancel()
        appsFlushTask = nil
        pendingApps.withLock { $0.removeAll() }
        installedApps = records
        appsScanWasStopped = false
        isScanningApps = false
    }

    func stopAppIndexing() {
        guard isScanningApps || appsTask != nil else { return }
        performance.end(.apps, .cancelled)
        let currentGen = appsGeneration
        appsTask?.cancel()
        appsTask = nil
        appsFlushTask?.cancel()
        appsFlushTask = nil
        flushPendingApps(generation: currentGen)
        appsGeneration &+= 1
        appsScanWasStopped = true
        isScanningApps = false
    }

    private func scheduleAppBatch(generation: Int) {
        let delayMs = installedApps.isEmpty ? 12 : 150
        appsFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard let self, !Task.isCancelled, self.appsGeneration == generation else { return }
            self.appsFlushTask = nil
            self.flushPendingApps(generation: generation)
        }
    }

    private func flushPendingApps(generation: Int) {
        guard appsGeneration == generation else { return }
        let batch = pendingApps.withLock { records in
            defer { records = [:] }
            return records
        }
        guard !batch.isEmpty else { return }
        var byId = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.id, $0) })
        for (id, app) in batch {
            if let existing = byId[id], app.totalBytes == 0, existing.totalBytes > 0 {
                continue
            }
            byId[id] = app
        }
        installedApps = Self.sortInstalledApps(Array(byId.values))
    }

    func appRemovalRequest(for app: InstalledAppRecord?) -> AppRemovalRequest? {
        guard activeScreen == "system_apps", !isScanningApps, !appsScanWasStopped, !isRemovingApp,
              completedAppsGeneration == appsGeneration, let app, !app.footprints.isEmpty,
              installedApps.contains(app) else { return nil }
        return AppRemovalRequest(app: app, generation: appsGeneration, preview: isDryRunMode)
    }

    func canConfirmAppRemoval(_ plan: AppRemoval, selected: InstalledAppRecord?) -> Bool {
        appRemovalRequest(for: selected) == plan.request && Set(plan.identities.keys) == Set(plan.request.paths)
    }

    func uninstallApp(_ plan: AppRemoval, selected: InstalledAppRecord?) {
        guard canConfirmAppRemoval(plan, selected: selected) else {
            showToast("Selection changed. Review the app again.")
            return
        }
        let app = plan.request.app
        let title = "App Uninstaller · \(app.name)"
        if plan.request.preview {
            recordDryRunReceipt(paths: plan.request.paths, title: title, scope: "/Applications", knownBytes: app.totalBytes)
            return
        }
        isRemovingApp = true
        completedAppsGeneration = nil
        Task { [weak self] in
            let rec = await LiveSystemEngine.shared.movePathsToTrash(
                plan.request.paths, title: title, scope: "/Applications", expected: plan.identities,
                measuredBytes: Dictionary(uniqueKeysWithValues: app.footprints.map { ($0.path, $0.bytes) })
            )
            guard let self else { return }
            self.isRemovingApp = false
            if let rec {
                self.refreshHistory()
                self.showToast("Moved \(rec.itemCount) of \(plan.request.paths.count) items for \(app.name) to Trash")
            } else {
                self.showToast("App files changed. Review the refreshed index.")
            }
            self.scanApps()
            self.volume = await LiveSystemEngine.shared.readVolumeStats()
        }
    }

    func scanStartup() {
        guard !isScanningStartup else { return }
        performance.start(.startup)
        isScanningStartup = true
        startupTask = Task { [weak self] in
            let items = await LiveSystemEngine.shared.scanStartupItems()
            guard let self, !Task.isCancelled else { return }
            async let running = LiveSystemEngine.systemProbe("/bin/launchctl", ["list"])
            async let disabled = LiveSystemEngine.systemProbe("/bin/launchctl", ["print-disabled", "gui/\(getuid())"])
            async let services = LiveSystemEngine.systemProbe("/bin/launchctl", ["print", "system"])
            let (state, overrides, system) = await (running, disabled, services)
            guard !Task.isCancelled else { return }
            self.launchAgents = Self.enrichStartupItems(items, running: state.text, disabled: overrides.text, system: system.text)
            self.startupStateIsKnown = (state.issue ?? overrides.issue ?? system.issue) == nil
            self.refreshPolicy.markRefreshed(screenId: "system_startup")
            self.isScanningStartup = false
            self.performance.complete(.startup, selected: self.selectedPage)
            self.persistBootTimelineCache()
        }
    }

    func revealStartupItem(_ item: StartupAgentCard) {
        let fm = FileManager.default
        if fm.fileExists(atPath: item.id) {
            NSWorkspace.shared.selectFile(item.id, inFileViewerRootedAtPath: "")
        } else if !item.program.isEmpty && fm.fileExists(atPath: item.program) {
            NSWorkspace.shared.selectFile(item.program, inFileViewerRootedAtPath: "")
        } else {
            showToast("Startup item configuration file is no longer on disk")
        }
    }

    func runHealthCheck() {
        guard !isCheckingHealth else { return }
        performance.start(.health)
        isCheckingHealth = true
        let access = refreshFullDiskAccessStatus()
        healthTask = Task { [weak self] in
            let result = await LiveSystemEngine.shared.runHealthDiagnostics(fullDiskAccess: access.value) { [weak self] tiles in
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled else { return }
                    self?.healthTiles = tiles
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.healthScore = result.score
            self.healthTiles = result.tiles
            self.localSnapshots = result.snapshots
            self.ssdSmartSummary = result.ssdSummary
            self.isCheckingHealth = false
            self.performance.complete(.health, selected: self.selectedPage)
            self.refreshPolicy.markRefreshed(screenId: "system_health")
            self.persistHealthMatrixCache()
        }
    }

    func clearDnsCache() {
        Task { [weak self] in
            let ok = await LiveSystemEngine.shared.flushDnsCache()
            guard let self else { return }
            self.showToast(ok ? "The DNS cache is empty" : "macOS didn’t clear the DNS cache")
        }
    }

    func applyHealthAction(for tile: HealthDiagnosticTile) {
        switch tile.id {
        case "fda":
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
        default:
            runHealthCheck()
        }
    }

    func refreshHistory() {
        guard !isRefreshingHistory else { return }
        performance.start(.history)
        isRefreshingHistory = true
        historyTask = Task { [weak self] in
            let records = await LiveSystemEngine.shared.loadHistory()
            guard let self, !Task.isCancelled else { return }
            self.history = Self.deduplicateHistory(records)
            self.refreshPolicy.markRefreshed(screenId: "activity_history")
            self.isRefreshingHistory = false
            self.performance.complete(.history, selected: self.selectedPage)
        }
    }

    @discardableResult
    func recordDryRunReceipt(
        paths: [String],
        title: String,
        scope: String,
        knownBytes: Int64? = nil
    ) -> Task<Void, Never> {
        let customHistoryURL = historyPersistenceURLOverride
        let task = Task { [weak self] in
            let fm = FileManager.default
            var seen = Set<String>()
            let eligible = paths.compactMap { raw -> String? in
                let std = URL(fileURLWithPath: raw).standardizedFileURL.path
                guard !std.hasSuffix("/Downloads"),
                      !std.hasSuffix("/.Trash"),
                      std != "/var/db",
                      !std.hasPrefix("/var/db/"),
                      !SafetyGuard.isProtectedPath(std),
                      fm.fileExists(atPath: std) else { return nil }
                guard seen.insert(std).inserted else { return nil }
                return std
            }

            let simulatedBytes: Int64
            if let known = knownBytes, known > 0, !eligible.isEmpty {
                simulatedBytes = known
            } else {
                var measured: Int64 = 0
                for path in eligible {
                    let (bytes, _) = await LiveSystemEngine.shared.measureDirectoryAllocated(atPath: path)
                    measured += bytes
                }
                simulatedBytes = measured
            }

            let vol = await LiveSystemEngine.shared.readVolumeStats()
            let rec = OperationRecord(
                id: Self.makeUniqueReceiptId(prefix: "dry"),
                timestamp: Date(),
                title: title,
                scope: scope,
                reclaimedBytes: simulatedBytes,
                itemCount: eligible.count,
                freeBeforeBytes: vol.freeBytes,
                freeAfterBytes: vol.freeBytes,
                status: "Dry Run"
            )
            let updatedHistory = await Task.detached(priority: .utility) {
                Self.appendPersistedHistoryRecord(rec, to: customHistoryURL)
            }.value
            guard let self else { return }
            self.volume = vol
            self.history = updatedHistory
            self.showToast("Dry Run · \(rec.itemCount) item\(rec.itemCount == 1 ? "" : "s") (\(self.formatBytes(rec.reclaimedBytes))) — no files moved")
        }
        lastDryRunTask = task
        return task
    }

    func exportHistoryToFile() {
        guard !history.isEmpty else {
            showToast("There is nothing to export yet")
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export activity"
        panel.nameFieldStringValue = "history.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let records = history
        do {
            let data = try Self.encodeHistoryLedgerJSON(records)
            try data.write(to: url, options: .atomic)
            showToast("Saved \(records.count) entr\(records.count == 1 ? "y" : "ies") to \(url.lastPathComponent)")
        } catch {
            showToast("Couldn’t save the file: \(error.localizedDescription)")
        }
    }

    func copyHistory() {
        guard let data = try? Self.encodeHistoryLedgerJSON(history) else { return showToast("Couldn’t copy the activity") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
        showToast("Copied \(history.count) entr\(history.count == 1 ? "y" : "ies")")
    }

    func askToQuit(_ process: LiveProcessRow) {
        Task { [weak self] in
            var message: String
            switch RunningProcess.askToQuit(process) {
            case .alreadyEnded: message = "\(process.name) had already ended"
            case .refused: message = "macOS doesn’t let FerroDisk quit \(process.name)"
            case .asked:
                for _ in 0..<12 where RunningProcess.isRunning(process) { try? await Task.sleep(for: .milliseconds(250)) }
                message = RunningProcess.isRunning(process)
                    ? "\(process.name) is still running. It may be waiting for your answer." : "\(process.name) has quit"
            }
            self?.showToast(message)
            let rows = await LiveSystemEngine.shared.sampleProcessList()
            self?.applyProcessSample(rows)
        }
    }

    // MARK: - Native Swift ACP & Streaming AI Studio

    func probeAiProviders() {
        guard !isProbingAiProviders else { return }
        isProbingAiProviders = true
        aiProvidersProbedOnce = true
        Task { [weak self] in
            let probed = await AcpProviderCatalog.probeProviders()
            guard let self else { return }
            self.availableAiProviders = probed
            self.isProbingAiProviders = false

            // Keep user selection if available; otherwise choose the best available provider.
            if let current = probed.first(where: { $0.id == self.selectedAiAgent && $0.isAvailable }) {
                self.aiTransportLabel = current.descriptor.transport.displayBadge
            } else if let best = probed.first(where: \.isAvailable) {
                self.selectedAiAgent = best.id
                self.aiTransportLabel = best.descriptor.transport.displayBadge
            }
        }
    }

    func switchAiProvider(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != selectedAiAgent else { return }
        selectedAiAgent = trimmed
        if let match = availableAiProviders.first(where: { $0.id == trimmed }) {
            aiTransportLabel = match.descriptor.transport.displayBadge
        }
        resetAiSession(clearMessages: false)
    }

    func resetAiSession(clearMessages: Bool = true) {
        aiPromptTask?.cancel()
        aiPromptTask = nil
        acpFlushTask?.cancel()
        acpFlushTask = nil
        acpPacerTask?.cancel()
        acpPacerTask = nil
        acpEventConsumerTask?.cancel()
        acpEventConsumerTask = nil
        pendingTextBuffer = ""
        pendingThinkingBuffer = ""
        rawStreamedText = ""
        streamPacer.reset()
        streamingDraft.reset()
        activeAiMessageId = nil
        isAiThinking = false
        aiPlanEntries = []
        pendingAiPermissions = []
        aiSessionState = "Ready"

        if let session = activeAcpSession {
            activeAcpSession = nil
            activeAcpSessionProviderId = nil
            Task.detached { await session.close() }
        }

        if clearMessages {
            aiMessages = [
                AiChatMessage(
                    isUser: false,
                    text: "New session started on \(volume.name) (\(formatBytes(volume.freeBytes)) free of \(formatBytes(volume.totalBytes))). Ask me to audit caches, find large files, or inspect disk activity.",
                    actionTitle: "Run Deep Scan",
                    actionTargetScreen: "storage_cleanup",
                    providerLabel: "Ferro Core"
                ),
            ]
            persistAiStudioCache()
        }
    }

    func resolveAiPermission(requestId: UInt64, resolution: AcpPermissionResolution) {
        pendingAiPermissions.removeAll { $0.requestId == requestId }
        guard let session = activeAcpSession else { return }
        Task { await session.resolvePermission(requestId: requestId, resolution: resolution) }
    }

    func approveAiProposal(_ proposalId: String, messageId: UUID) {
        guard let msgIdx = aiMessages.firstIndex(where: { $0.id == messageId }),
              let propIdx = aiMessages[msgIdx].proposals.firstIndex(where: { $0.id == proposalId }) else {
            return
        }
        let proposal = aiMessages[msgIdx].proposals[propIdx]
        guard proposal.status == .pending else { return }

        // Re-verify every path against SafetyGuard right before execution.
        let safePaths = proposal.targetPaths.filter { !SafetyGuard.isProtectedPath($0) }
        guard !safePaths.isEmpty else {
            aiMessages[msgIdx].proposals[propIdx].status = .blocked
            showToast("Blocked by SafetyGuard — no removable paths left")
            return
        }

        if isDryRunMode {
            recordDryRunReceipt(
                paths: safePaths,
                title: "AI Proposal · \(proposal.title)",
                scope: proposal.scope,
                knownBytes: proposal.estimatedBytes
            )
            aiMessages[msgIdx].proposals[propIdx].status = .dryRunComplete
            for path in safePaths {
                recordMemoryDecision(path: path, label: proposal.title, scope: proposal.scope, approved: true, isProtected: false)
            }
            return
        }

        let targetTitle = proposal.title
        let targetScope = proposal.scope
        Task { [weak self] in
            let receipt = await LiveSystemEngine.shared.movePathsToTrash(
                safePaths,
                title: "AI Proposal · \(targetTitle)",
                scope: targetScope
            )
            guard let self else { return }
            if let mIdx = self.aiMessages.firstIndex(where: { $0.id == messageId }),
               let pIdx = self.aiMessages[mIdx].proposals.firstIndex(where: { $0.id == proposalId }) {
                self.aiMessages[mIdx].proposals[pIdx].status = .executed
            }
            for path in safePaths {
                self.recordMemoryDecision(path: path, label: targetTitle, scope: targetScope, approved: true, isProtected: false)
            }
            self.history = Self.deduplicateHistory([receipt] + self.history)
            self.volume = await LiveSystemEngine.shared.readVolumeStats()
            self.showToast("Moved \(receipt.itemCount) item(s) to Trash (\(self.formatBytes(receipt.reclaimedBytes)))")
        }
    }

    func declineAiProposal(_ proposalId: String, messageId: UUID) {
        guard let msgIdx = aiMessages.firstIndex(where: { $0.id == messageId }),
              let propIdx = aiMessages[msgIdx].proposals.firstIndex(where: { $0.id == proposalId }) else {
            return
        }
        let proposal = aiMessages[msgIdx].proposals[propIdx]
        aiMessages[msgIdx].proposals[propIdx].status = .declined
        for path in proposal.targetPaths {
            recordMemoryDecision(path: path, label: proposal.title, scope: proposal.scope, approved: false, isProtected: SafetyGuard.isProtectedPath(path))
        }
    }

    func submitAiPrompt(_ prompt: String, agent: String? = nil) {
        let q = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let agent, !agent.isEmpty, agent != selectedAiAgent {
            switchAiProvider(agent)
        }

        aiMessages.append(AiChatMessage(isUser: true, text: q))

        let fallback = buildLocalTelemetryReply(for: q)
        let probedMatch = availableAiProviders.first(where: { $0.id == selectedAiAgent && $0.isAvailable })
            ?? availableAiProviders.first(where: \.isAvailable)

        guard aiUseLocalCli,
              let chosen = probedMatch,
              chosen.descriptor.transport != .localTelemetry else {
            aiTransportLabel = "Local"
            aiSessionState = aiUseLocalCli ? "Offline Fallback" : "Local"
            var reply = fallback
            if aiMutationsOn {
                reply.proposals = synthesizeLocalProposals(for: q)
            }
            streamLocalReplySmoothly(reply)
            return
        }

        aiPromptTask?.cancel()
        acpPacerTask?.cancel()
        acpPacerTask = nil
        aiPlanEntries = []
        pendingAiPermissions = []
        pendingTextBuffer = ""
        pendingThinkingBuffer = ""
        rawStreamedText = ""
        streamPacer.reset()
        isAiThinking = true
        aiTransportLabel = chosen.descriptor.transport.displayBadge
        aiSessionState = "Connecting…"

        streamingDraft.reset()
        streamingDraft.isActive = true
        streamingDraft.providerLabel = chosen.descriptor.displayName
        streamingDraft.phaseLabel = "Connecting…"
        streamingDraft.actionTitle = fallback.actionTitle
        streamingDraft.actionTargetScreen = fallback.actionTargetScreen
        streamingDraft.scrollTick &+= 1
        lastScrollTickTime = CFAbsoluteTimeGetCurrent()
        startStreamPacerLoop()

        let dossier = buildSystemDossier()
        let allowProposals = aiMutationsOn
        let candidateSummary = buildProposalCandidateSummary()
        let activeVoiceDirectives = voicePreferences.binding(for: .detectiveChat) == .disabled
            ? nil
            : cachedDirectivesBySurface[.detectiveChat]
        let systemPrompt = dossier.renderDetectivePrompt(
            allowProposals: allowProposals,
            candidateSummary: candidateSummary,
            voiceDirectives: activeVoiceDirectives,
            availability: dossierAvailability
        )

        aiPromptTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let session = try await self.ensureActiveAcpSession(for: chosen)
                guard !Task.isCancelled else { return }
                self.aiSessionState = "Streaming…"
                self.streamingDraft.phaseLabel = "Thinking…"
                await session.sendPrompt(q, systemContext: systemPrompt, allowProposals: allowProposals)
            } catch {
                guard !Task.isCancelled else { return }
                self.aiSessionState = "Offline Fallback"
                self.commitStreamingDraft(
                    fallbackText: fallback.text,
                    overrideProviderLabel: "Ferro Core (Local Fallback)",
                    fallbackProposals: allowProposals ? self.synthesizeLocalProposals(for: q) : [],
                    immediateFlush: true
                )
            }
        }
    }

    func cancelAiPrompt() {
        aiPromptTask?.cancel()
        aiPromptTask = nil
        acpFlushTask?.cancel()
        acpFlushTask = nil
        acpPacerTask?.cancel()
        acpPacerTask = nil
        flushPendingThinkingIntoDraft()
        let tail = streamPacer.flushAll()
        if !tail.isEmpty {
            streamingDraft.visibleText += tail
        }
        let committedText = streamingDraft.visibleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if streamingDraft.isActive {
            let finalMsg = AiChatMessage(
                isUser: false,
                text: committedText.isEmpty ? "Stopped before reply." : streamingDraft.visibleText,
                actionTitle: streamingDraft.actionTitle,
                actionTargetScreen: streamingDraft.actionTargetScreen,
                thinkingText: streamingDraft.thinkingText,
                toolCalls: streamingDraft.toolCalls,
                proposals: streamingDraft.proposals,
                isStreaming: false,
                providerLabel: streamingDraft.providerLabel
            )
            aiMessages.append(finalMsg)
        }
        streamingDraft.reset()
        streamPacer.reset()
        rawStreamedText = ""
        isAiThinking = false
        aiSessionState = activeAcpSession != nil ? "Connected" : "Ready"
        activeAiMessageId = nil
        if let session = activeAcpSession {
            Task { await session.cancelRun() }
        }
    }

    private func streamLocalReplySmoothly(_ reply: AiChatMessage) {
        aiPromptTask?.cancel()
        acpPacerTask?.cancel()
        pendingThinkingBuffer = ""
        rawStreamedText = reply.text
        streamPacer.reset()
        streamPacer.enqueue(reply.text)

        isAiThinking = true
        streamingDraft.reset()
        streamingDraft.isActive = true
        streamingDraft.providerLabel = reply.providerLabel
        streamingDraft.phaseLabel = "Streaming…"
        streamingDraft.actionTitle = reply.actionTitle
        streamingDraft.actionTargetScreen = reply.actionTargetScreen
        streamingDraft.proposals = reply.proposals
        streamingDraft.scrollTick &+= 1
        lastScrollTickTime = CFAbsoluteTimeGetCurrent()
        startStreamPacerLoop()

        aiPromptTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = CFAbsoluteTimeGetCurrent() + 0.9
            while !Task.isCancelled && self.streamPacer.hasPendingOutput && CFAbsoluteTimeGetCurrent() < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            guard !Task.isCancelled else { return }
            self.commitStreamingDraft(
                fallbackText: reply.text,
                overrideProviderLabel: nil,
                fallbackProposals: reply.proposals,
                immediateFlush: true
            )
        }
    }

    func syncUniversalMcpHarnesses(forceInstall: Bool = false) {
        guard !isSyncingMcpHarnesses else { return }
        isSyncingMcpHarnesses = true
        let bundledPath = Self.resolveMcpServerBinaryPath()
        let lastInstalledVersion = UserDefaults.standard.string(forKey: Self.mcpAutoInstallVersionKey)
        let targetVersion = Self.currentMcpSchemaVersion

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let registrar = HarnessMcpRegistrar()
            let canonicalExists = FileManager.default.isExecutableFile(atPath: registrar.canonicalBinaryURL.path)
            // A preview never replaces the command and harness entries of the normal app.
            let needsInstall = !AppFolders.current.isPreview
                && (forceInstall || (lastInstalledVersion != targetVersion) || !canonicalExists)

            let report: HarnessMcpSyncReport
            var didInstall = false
            if needsInstall, let src = bundledPath {
                if let installed = try? registrar.installBinary(from: URL(fileURLWithPath: src), dryRun: false) {
                    report = registrar.registerAllDetected(binaryPath: installed.path, dryRun: false)
                    didInstall = true
                } else {
                    report = registrar.registerAllDetected(binaryPath: src, dryRun: false)
                }
            } else {
                let expected = canonicalExists ? registrar.canonicalBinaryURL.path : bundledPath
                report = registrar.status(expectedBinaryPath: expected)
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mcpSyncReport = report
                self.isMcpDetectiveAvailable = FileManager.default.isExecutableFile(atPath: report.installedBinaryPath)
                    || (bundledPath != nil)
                self.isSyncingMcpHarnesses = false
                if didInstall {
                    UserDefaults.standard.set(targetVersion, forKey: Self.mcpAutoInstallVersionKey)
                }
                if forceInstall {
                    self.showToast("MCP synced to \(report.registeredCount)/\(report.detectedCount) detected harnesses")
                }
            }
        }
    }

    static func resolveMcpServerBinaryPath() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("ferrodisk-mcp").path)
        }
        if let executableURL = Bundle.main.executableURL {
            let dir = executableURL.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent("ferrodisk-mcp").path)
        }
        let canonical = HarnessMcpRegistrar().canonicalBinaryURL.path
        candidates.append(canonical)
        let cwd = fm.currentDirectoryPath
        candidates.append("\(cwd)/.build/release/ferrodisk-mcp")
        candidates.append("\(cwd)/.build/debug/ferrodisk-mcp")
        candidates.append("\(cwd)/macos-swiftui/.build/release/ferrodisk-mcp")
        candidates.append("\(cwd)/macos-swiftui/.build/debug/ferrodisk-mcp")

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func ensureActiveAcpSession(for probed: AcpProbedProvider) async throws -> any AcpSessionHandle {
        if let existing = activeAcpSession, activeAcpSessionProviderId == probed.id {
            return existing
        }
        if let old = activeAcpSession {
            acpEventConsumerTask?.cancel()
            activeAcpSession = nil
            activeAcpSessionProviderId = nil
            await old.close()
        }

        let session = AcpSessionFactory.makeSession(for: probed)
        acpEventConsumerTask = Task(priority: .userInitiated) { [weak self] in
            for await envelope in session.events {
                if Task.isCancelled { break }
                guard let self else { break }
                self.handleAcpEnvelope(envelope)
            }
        }

        let mcpPath = Self.resolveMcpServerBinaryPath()
        isMcpDetectiveAvailable = mcpPath != nil
        let mcpSpecs: [AcpMcpServerSpec] = mcpPath.map {
            [AcpMcpServerSpec(name: "ferrodisk-detective", command: $0)]
        } ?? []

        let config = AcpSessionConfig(
            cwd: NSHomeDirectory(),
            mcpServers: mcpSpecs,
            handshakeTimeoutSeconds: 20.0,
            permissionTimeoutSeconds: 120.0,
            allowMutations: aiMutationsOn
        )
        do {
            try await session.start(config: config)
            activeAcpSession = session
            activeAcpSessionProviderId = probed.id
            aiSessionState = "Connected"
            return session
        } catch {
            acpEventConsumerTask?.cancel()
            acpEventConsumerTask = nil
            await session.close()
            throw error
        }
    }

    private func handleAcpEnvelope(_ envelope: AgentUiEventEnvelope) {
        switch envelope.event {
        case .sessionReady(_, _, let transportLabel):
            aiTransportLabel = transportLabel
            aiSessionState = "Connected"

        case .runStarted:
            isAiThinking = true
            aiSessionState = "Streaming…"
            streamingDraft.phaseLabel = "Thinking…"

        case .thinkingMessageContent(_, let delta):
            pendingThinkingBuffer += delta
            if streamingDraft.visibleText.isEmpty && streamingDraft.toolCalls.allSatisfy({ $0.status.isTerminal }) {
                streamingDraft.phaseLabel = "Thinking…"
            }

        case .textMessageContent(_, let delta):
            rawStreamedText += delta
            streamPacer.enqueue(delta)
            streamingDraft.phaseLabel = "Streaming…"

        case .toolCallStart(let id, let name, let kind, let status):
            let shortName = name.components(separatedBy: "__").last ?? name
            if let existingIdx = streamingDraft.toolCalls.firstIndex(where: { $0.id == id }) {
                streamingDraft.toolCalls[existingIdx].status = status
            } else {
                streamingDraft.toolCalls.append(
                    AiToolCallRecord(id: id, name: shortName, kind: kind, status: status, argsSummary: "")
                )
            }
            streamingDraft.phaseLabel = "Using \(shortName)…"
            bumpScrollTick(force: true)

        case .toolCallArgs(let id, let summary):
            if let tIdx = streamingDraft.toolCalls.firstIndex(where: { $0.id == id }) {
                streamingDraft.toolCalls[tIdx].argsSummary = summary
            }

        case .toolCallEnd(let id, let status):
            if let tIdx = streamingDraft.toolCalls.firstIndex(where: { $0.id == id }) {
                streamingDraft.toolCalls[tIdx].status = status
            }
            if streamingDraft.toolCalls.allSatisfy({ $0.status.isTerminal }) {
                streamingDraft.phaseLabel = streamingDraft.visibleText.isEmpty ? "Thinking…" : "Streaming…"
            }
            bumpScrollTick(force: true)

        case .planUpdated(let entries):
            aiPlanEntries = entries

        case .permissionRequested(let request):
            // Read-only guard automatically declines mutating requests.
            if !aiMutationsOn && request.toolKind.isMutating {
                if let session = activeAcpSession {
                    Task { await session.resolvePermission(requestId: request.requestId, resolution: .declined) }
                }
                showToast("Read-only guard declined: \(request.title)")
            } else {
                pendingAiPermissions.append(request)
            }

        case .proposalEmitted(let proposal):
            guard aiMutationsOn else { return }
            if !streamingDraft.proposals.contains(where: { $0.id == proposal.id }) {
                streamingDraft.proposals.append(proposal)
            }

        case .runFinished:
            let lastQ = aiMessages.last(where: \.isUser)?.text ?? ""
            let fb = buildLocalTelemetryReply(for: lastQ)
            let fbProposals = aiMutationsOn ? synthesizeLocalProposals(for: lastQ) : []
            Task { @MainActor [weak self] in
                guard let self else { return }
                let drainDeadline = CFAbsoluteTimeGetCurrent() + 0.35
                while self.streamingDraft.isActive && self.streamPacer.hasPendingOutput && CFAbsoluteTimeGetCurrent() < drainDeadline {
                    try? await Task.sleep(for: .milliseconds(25))
                }
                guard self.streamingDraft.isActive else { return }
                self.commitStreamingDraft(
                    fallbackText: fb.text,
                    overrideProviderLabel: nil,
                    fallbackProposals: fbProposals,
                    immediateFlush: true
                )
            }

        case .runError(_, _, let message):
            let lastQ = aiMessages.last(where: \.isUser)?.text ?? ""
            let fb = buildLocalTelemetryReply(for: lastQ)
            let hadText = !rawStreamedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hadText {
                showToast(message)
            } else {
                aiSessionState = "Offline Fallback"
            }
            commitStreamingDraft(
                fallbackText: fb.text,
                overrideProviderLabel: hadText ? nil : "Ferro Core (Local Fallback)",
                fallbackProposals: aiMutationsOn ? synthesizeLocalProposals(for: lastQ) : [],
                immediateFlush: true
            )

        case .textMessageStart, .textMessageEnd, .thinkingMessageStart, .thinkingMessageEnd:
            break
        }
    }

    private func startStreamPacerLoop() {
        acpPacerTask?.cancel()
        acpPacerTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.streamingDraft.isActive {
                self.flushPendingThinkingIntoDraft()
                let chunk = self.streamPacer.drainNextChunk()
                if !chunk.isEmpty {
                    self.streamingDraft.visibleText += chunk
                    self.bumpScrollTick(force: chunk.contains("\n"))
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private func flushPendingThinkingIntoDraft() {
        guard !pendingThinkingBuffer.isEmpty else { return }
        streamingDraft.thinkingText += pendingThinkingBuffer
        pendingThinkingBuffer = ""
        bumpScrollTick(force: false)
    }

    private func bumpScrollTick(force: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if force || now - lastScrollTickTime >= 0.1 {
            lastScrollTickTime = now
            streamingDraft.scrollTick &+= 1
        }
    }

    private func commitStreamingDraft(
        fallbackText: String,
        overrideProviderLabel: String?,
        fallbackProposals: [AcpCleanupProposal],
        immediateFlush: Bool
    ) {
        acpPacerTask?.cancel()
        acpPacerTask = nil
        acpFlushTask?.cancel()
        acpFlushTask = nil
        flushPendingThinkingIntoDraft()

        if immediateFlush {
            let tail = streamPacer.flushAll()
            if !tail.isEmpty {
                streamingDraft.visibleText += tail
            }
        }

        let sourceForExtraction = rawStreamedText.isEmpty ? streamingDraft.visibleText : rawStreamedText
        let extraction = AcpProposalParser.extractProposals(
            from: sourceForExtraction,
            allowProposals: aiMutationsOn,
            isProtectedPath: { SafetyGuard.isProtectedPath($0) }
        )

        var mergedProposals = streamingDraft.proposals
        for prop in extraction.proposals where !mergedProposals.contains(where: { $0.id == prop.id }) {
            mergedProposals.append(prop)
        }

        var finalText = extraction.cleanedText
        var finalLabel = overrideProviderLabel ?? (streamingDraft.providerLabel.isEmpty ? "Ferro Core" : streamingDraft.providerLabel)
        if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finalText = fallbackText
            if mergedProposals.isEmpty {
                mergedProposals = fallbackProposals
            }
            if overrideProviderLabel == nil {
                finalLabel = "Ferro Core (Local Fallback)"
            }
            aiSessionState = "Offline Fallback"
        } else if aiSessionState != "Offline Fallback" {
            aiSessionState = activeAcpSession != nil ? "Connected" : "Ready"
        }

        let finalMessage = AiChatMessage(
            isUser: false,
            text: finalText,
            actionTitle: streamingDraft.actionTitle,
            actionTargetScreen: streamingDraft.actionTargetScreen,
            thinkingText: streamingDraft.thinkingText,
            toolCalls: streamingDraft.toolCalls,
            proposals: mergedProposals,
            isStreaming: false,
            providerLabel: finalLabel
        )
        aiMessages.append(finalMessage)

        streamingDraft.reset()
        streamPacer.reset()
        rawStreamedText = ""
        pendingTextBuffer = ""
        pendingThinkingBuffer = ""
        isAiThinking = false
        activeAiMessageId = nil
        persistAiStudioCache()
    }

    func scanDevFootprints(extraRoots: [String] = [], opportunistic: Bool = false) {
        if isScanningDevFootprints {
            guard isOpportunisticScan && !opportunistic else { return }
            cancelOpportunisticDevScan()
        }
        devFootprintGeneration &+= 1
        let gen = devFootprintGeneration
        previousFootprintReport = devFootprintReport
        isOpportunisticScan = opportunistic
        isScanningDevFootprints = true
        performance.start(.ai)
        let options = DevFootprintScanOptions(extraRoots: extraRoots)
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let progress: @Sendable (DevFootprintReport) -> Void = { [weak self] report in
            Task { @MainActor [weak self] in
                guard let self, self.devFootprintGeneration == gen, self.isScanningDevFootprints else { return }
                self.devFootprintReport = report
            }
        }
        devFootprintTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let report = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        let report = DevFootprintDetective.scan(
                            options: options, isCancelled: { cancelled.withLock { $0 } }, onProgress: progress
                        )
                        continuation.resume(returning: report)
                    }
                }
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
            guard let self, !Task.isCancelled, self.devFootprintGeneration == gen else { return }
            self.devFootprintReport = report
            self.completedDevFootprintGeneration = gen
            self.devFootprintTask = nil
            self.isScanningDevFootprints = false
            self.performance.complete(.ai, selected: self.selectedPage)
            self.isOpportunisticScan = false
            self.previousFootprintReport = nil
            self.refreshPolicy.markRefreshed(screenId: "ai_core")
            self.persistAiStudioCache()
            let observations = report.findings.prefix(30).map { (path: $0.path, label: $0.label, bytes: $0.allocatedBytes) }
            self.recordMemoryObservations(Array(observations), discoveredRoots: report.rootsScanned)
        }
    }

    func cancelOpportunisticDevScan() {
        guard isOpportunisticScan else { return }
        performance.end(.ai, .cancelled)
        devFootprintGeneration &+= 1
        devFootprintTask?.cancel()
        devFootprintTask = nil
        isOpportunisticScan = false
        isScanningDevFootprints = false
        devFootprintReport = previousFootprintReport
        previousFootprintReport = nil
    }

    func hydrateDetectiveContextIfNeeded() {
        guard activeScreen == "ai_core", !isScanningDevFootprints,
              refreshPolicy.shouldAutoRefresh(screenId: "ai_core", cooldownSeconds: 45) else { return }
        scanDevFootprints(opportunistic: true)
    }

    // MARK: - On-Device Machine Memory

    private func applyMemorySnapshot(
        _ snap: MachineMemorySnapshot,
        hotspots: [MemoryGrowthHotspot],
        summary: String
    ) {
        machineMemory = snap
        growthHotspots = hotspots
        learnedContextSummary = summary
        keepSuppressedPaths = snap.preferences
            .filter { $0.sentiment == .keep }
            .map(\.path)
    }

    private func isMemorySuppressed(_ path: String) -> Bool {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        return keepSuppressedPaths.contains { std == $0 || std.hasPrefix($0 + "/") }
    }

    func recordMemoryObservations(
        _ observations: [(path: String, label: String, bytes: Int64)],
        discoveredRoots: [String]
    ) {
        guard !observations.isEmpty || !discoveredRoots.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.memoryStore.recordObservations(observations, discoveredRoots: discoveredRoots)
            let hotspots = await self.memoryStore.computeGrowthHotspots(minDeltaBytes: 100_000_000)
            let summary = await self.memoryStore.renderDossierSummary()
            self.applyMemorySnapshot(snap, hotspots: hotspots, summary: summary)
        }
    }

    func recordMemoryDecision(
        path: String,
        label: String,
        scope: String,
        approved: Bool,
        isProtected: Bool
    ) {
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.memoryStore.recordDecision(
                path: path,
                label: label,
                scope: scope,
                approved: approved,
                isProtected: isProtected
            )
            let hotspots = await self.memoryStore.computeGrowthHotspots(minDeltaBytes: 100_000_000)
            let summary = await self.memoryStore.renderDossierSummary()
            self.applyMemorySnapshot(snap, hotspots: hotspots, summary: summary)
        }
    }

    func removeMemoryPreference(_ id: String) {
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.memoryStore.deletePreference(id: id)
            let hotspots = await self.memoryStore.computeGrowthHotspots(minDeltaBytes: 100_000_000)
            let summary = await self.memoryStore.renderDossierSummary()
            self.applyMemorySnapshot(snap, hotspots: hotspots, summary: summary)
        }
    }

    func removeLearnedRule(_ id: String) {
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.memoryStore.deleteLearnedRule(id: id)
            let hotspots = await self.memoryStore.computeGrowthHotspots(minDeltaBytes: 100_000_000)
            let summary = await self.memoryStore.renderDossierSummary()
            self.applyMemorySnapshot(snap, hotspots: hotspots, summary: summary)
        }
    }

    func resetMachineMemory() {
        Task { [weak self] in
            guard let self else { return }
            let snap = await self.memoryStore.resetAll()
            self.applyMemorySnapshot(snap, hotspots: [], summary: "")
            self.showToast("On-device learned profile reset")
        }
    }

    var dossierAvailability: Set<DossierSection> {
        var sections: Set<DossierSection> = []
        if volume.isKnown { sections.insert(.volume) }
        if !telemetryPaused, !processes.isEmpty, Date().timeIntervalSince(lastTelemetryTick) < 5 {
            sections.insert(.telemetry)
        }
        if !installedApps.isEmpty, !isScanningApps, !appsScanWasStopped { sections.insert(.apps) }
        if !launchAgents.isEmpty, !isScanningStartup { sections.insert(.startup) }
        if !healthTiles.isEmpty, !isCheckingHealth { sections.insert(.health) }
        return sections
    }

    func buildSystemDossier(learnedContextSummary overrideSummary: String? = nil) -> FerroSystemDossier {
        let volInfo = DossierVolumeInfo(
            name: volume.name,
            totalBytes: volume.totalBytes,
            freeBytes: volume.freeBytes
        )
        let strataItems = strata.map { item in
            DossierStratumItem(
                id: item.id,
                title: item.title,
                selectedBytes: selectedReclaimBytes(forStratum: item.id),
                enabled: isStrataEnabled(item.id)
            )
        }
        let folderSlices = sunburstSlices.prefix(8).map {
            DossierFolderSlice(name: $0.name, path: $0.path, bytes: $0.bytes)
        }
        let topLarge = largeFiles.prefix(8).map {
            DossierLargeFile(name: $0.name, path: $0.path, bytes: $0.bytes)
        }
        let dupSummary = currentDuplicateSummary
        let topProcs = processes.prefix(6).map {
            DossierProcessInfo(pid: $0.id, name: $0.name, cpuPercent: $0.cpu, memMB: $0.memMB)
        }
        let telemetryInfo = DossierTelemetryInfo(
            cpuPercent: cpuPercent,
            memUsedGB: memUsedGB,
            memTotalGB: memTotalGB,
            swapUsedMB: swapUsedMB,
            diskIoMBs: diskIoMBs,
            topProcesses: topProcs
        )
        let unusedCount = installedApps.filter(\.isUnused90Days).count
        let topAppsList = installedApps.prefix(5).map { "\($0.name) (\(formatBytes($0.totalBytes)))" }
        let appsInfo = DossierAppInfo(
            indexedCount: installedApps.count,
            unused90DayCount: unusedCount,
            topApps: topAppsList
        )
        let enabledStartup = launchAgents.filter(\.enabled).count
        let startupLabels = launchAgents.filter(\.enabled).prefix(5).map(\.name)
        let startupInfo = DossierStartupInfo(
            totalCount: launchAgents.count,
            enabledCount: enabledStartup,
            notableLabels: startupLabels
        )
        let healthReady = dossierAvailability.contains(.health)
        let healthInfo = DossierHealthInfo(
            score: healthReady ? healthScore : nil,
            localSnapshotCount: healthReady ? localSnapshots.count : 0,
            ssdSmartSummary: healthReady ? ssdSmartSummary : ""
        )
        let canOfferDevCleanup = hasCurrentDevFootprints
        let devItems = (devFootprintReport?.findings ?? []).map { finding in
            DossierDevFinding(
                label: finding.label,
                path: finding.path,
                category: finding.category.displayLabel,
                safety: finding.safety.riskLabel,
                allocatedBytes: finding.allocatedBytes,
                staleDays: finding.staleDays,
                canProposeCleanup: canOfferDevCleanup && finding.canProposeCleanup,
                reason: finding.reason
            )
        }
        let recentHist = history.prefix(3).map { "\($0.title) (\(formatBytes($0.reclaimedBytes)))" }.joined(separator: "; ")

        return FerroSystemDossier(
            volume: volInfo,
            strata: strataItems,
            sunburstRoot: sunburstRoot,
            topFolders: folderSlices,
            largeFiles: topLarge,
            duplicates: dupSummary,
            telemetry: telemetryInfo,
            apps: appsInfo,
            startup: startupInfo,
            health: healthInfo,
            devFindings: devItems,
            recentHistorySummary: recentHist,
            learnedContextSummary: overrideSummary ?? learnedContextSummary
        )
    }

    private var hasCurrentDevFootprints: Bool {
        !isScanningDevFootprints && completedDevFootprintGeneration == devFootprintGeneration
            && !refreshPolicy.shouldAutoRefresh(screenId: "ai_core", cooldownSeconds: 45)
    }

    func buildProposalCandidateSummary() -> String {
        var lines: [String] = []
        let readyStrata: [StrataScanResult]
        if case .ready = cleanupState { readyStrata = strata } else { readyStrata = [] }
        for s in readyStrata {
            if let targets = strataTargets[s.id] {
                for t in targets.prefix(4) where !SafetyGuard.isProtectedPath(t.path) && !isMemorySuppressed(t.path) && t.bytes > 0 {
                    lines.append("- \(t.label) | \(t.path) | \(t.bytes) bytes | \(t.riskLabel ?? "Recoverable")")
                }
            }
        }
        if hasCurrentDevFootprints, let devFindings = devFootprintReport?.findings {
            for f in devFindings where f.canProposeCleanup && !SafetyGuard.isProtectedPath(f.path) && !isMemorySuppressed(f.path) {
                lines.append("- \(f.label) | \(f.path) | \(f.allocatedBytes) bytes | \(f.safety.riskLabel)")
            }
        }
        return lines.isEmpty ? "(No scanned target paths yet)" : lines.prefix(16).joined(separator: "\n")
    }

    func synthesizeLocalProposals(for query: String) -> [AcpCleanupProposal] {
        guard aiMutationsOn else { return [] }
        let lower = query.lowercased()
        if lower.contains("worktree") || lower.contains("dev") || lower.contains("build") || lower.contains("docker") || lower.contains("model") || lower.contains("xcode") || lower.contains("filling") || lower.contains("full") {
            if hasCurrentDevFootprints, let findings = devFootprintReport?.findings {
                let safeDev = findings.filter { $0.canProposeCleanup && !SafetyGuard.isProtectedPath($0.path) && !isMemorySuppressed($0.path) }.prefix(3)
                if !safeDev.isEmpty {
                    return safeDev.map { finding in
                        AcpCleanupProposal(
                            id: "dev_\(finding.id)",
                            title: finding.label,
                            scope: "cleanup",
                            targetPaths: [finding.path],
                            estimatedBytes: finding.allocatedBytes,
                            riskLabel: finding.safety.riskLabel,
                            reason: "\(finding.reason) \(finding.rebuildHint)"
                        )
                    }
                }
            }
        }
        let stratumId: String
        if lower.contains("download") || lower.contains("installer") || lower.contains("trash") {
            stratumId = "trash"
        } else if lower.contains("log") {
            stratumId = "logs"
        } else {
            stratumId = "dev_caches"
        }
        guard case .ready = cleanupState, let targets = strataTargets[stratumId] else { return [] }
        let candidates = targets.filter { $0.bytes > 0 && !SafetyGuard.isProtectedPath($0.path) && !isMemorySuppressed($0.path) }.prefix(3)
        return candidates.map { item in
            AcpCleanupProposal(
                id: "local_\(item.id)",
                title: item.label,
                scope: stratumId == "trash" ? "downloads" : "cleanup",
                targetPaths: [item.path],
                estimatedBytes: item.bytes,
                riskLabel: item.riskLabel ?? "Recoverable",
                reason: item.ruleDescription ?? "Candidate from live storage scan."
            )
        }
    }

    func buildLocalTelemetryReply(for q: String) -> AiChatMessage {
        let available = dossierAvailability
        let lower = q.lowercased()
        if lower.contains("download") || lower.contains("installer") || lower.contains("trash") {
            guard case .ready = cleanupState else {
                return AiChatMessage(isUser: false, text: "Open Deep Cleanup to check for stale installers and Trash items.",
                                     actionTitle: "Review Cleanup Targets", actionTargetScreen: "storage_cleanup")
            }
            let trashTargets = strataTargets["trash"] ?? []
            let total = trashTargets.reduce(0 as Int64) { $0 + $1.bytes }
            let detail = trashTargets.isEmpty
                ? "No large stale installers detected in ~/Downloads right now."
                : "Found \(trashTargets.count) stale installer/trash targets totaling \(formatBytes(total)) — largest is \(trashTargets[0].label) (\(formatBytes(trashTargets[0].bytes)))."
            return AiChatMessage(
                isUser: false,
                text: detail,
                actionTitle: "Review Cleanup Targets",
                actionTargetScreen: "storage_cleanup"
            )
        } else if lower.contains("worktree") || lower.contains("build") || lower.contains("artifact") || lower.contains("docker") || lower.contains("model") || lower.contains("xcode") || lower.contains("filling") {
            let volumeNote = available.contains(.volume) ? "\(volume.name) has \(formatBytes(volume.usedBytes)) used. " : ""
            if let report = devFootprintReport, !report.findings.isEmpty {
                let topList = report.findings.prefix(3).map { "\($0.label) (\(formatBytes($0.allocatedBytes)), \($0.safety.riskLabel))" }.joined(separator: "; ")
                return AiChatMessage(
                    isUser: false,
                    text: "\(volumeNote)Detective found \(report.findings.count) dev footprints (\(formatBytes(report.reclaimableBytes)) reclaimable, \(report.protectedCount) protected): \(topList).",
                    actionTitle: "Open Storage Forge",
                    actionTargetScreen: "storage_cleanup"
                )
            }
            return AiChatMessage(
                isUser: false,
                text: volumeNote + (isScanningDevFootprints ? "Developer files are still being measured." : "No large developer files are listed."),
                actionTitle: "Open Disk Sunburst",
                actionTargetScreen: "storage_sunburst"
            )
        } else if lower.contains("cache") || lower.contains("free") || lower.contains("clean") || lower.contains("full") {
            guard available.contains(.volume), case .ready = cleanupState else {
                let status = available.contains(.volume) ? "\(formatBytes(volume.freeBytes)) free on \(volume.name). " : ""
                return AiChatMessage(isUser: false, text: status + "Open Deep Cleanup to check reclaimable space.",
                                     actionTitle: "Open Deep Cleanup", actionTargetScreen: "storage_cleanup")
            }
            let totalReclaim = totalSelectedReclaimBytes
            let fmt = formatBytes(totalReclaim)
            let top = selectedStrataSummary.max { $0.selectedBytes < $1.selectedBytes }
            let topSize = top.map { formatBytes($0.selectedBytes) } ?? "scanning…"
            let dossier = buildSystemDossier()
            let devNote = (devFootprintReport?.reclaimableBytes ?? 0) > 0
                ? " Dev Detective also spotted \(formatBytes(devFootprintReport?.reclaimableBytes ?? 0)) in rebuildable dev footprints."
                : ""
            return AiChatMessage(
                isUser: false,
                text: "\(volume.name) currently has \(formatBytes(volume.freeBytes)) free (\(volume.percentLabel) used; \(formatBytes(dossier.unaccountedBytes)) outside selected caches). Selected cleanup strata total \(fmt) — largest is \(top?.title ?? "Developer Caches") (\(topSize)).\(devNote)",
                actionTitle: "Open Storage Forge",
                actionTargetScreen: "storage_cleanup"
            )
        } else if lower.contains("process") || lower.contains("cpu") || lower.contains("busy") || lower.contains("ram") || lower.contains("mem") || lower.contains("swap") {
            guard available.contains(.telemetry), let topP = processes.first else {
                return AiChatMessage(
                    isUser: false, text: "Open Processes for a current CPU and memory reading.",
                    actionTitle: "Inspect Processes", actionTargetScreen: "system_processes"
                )
            }
            return AiChatMessage(
                isUser: false,
                text: String(format: "Live CPU load is %.1f%%, memory is %.1f / %.0f GB (swap %@). Top active process right now is %@ (PID %d, %.1f%% CPU, %@).", cpuPercent, memUsedGB, memTotalGB, formatMB(swapUsedMB), topP.name, topP.id, topP.cpu, formatMB(topP.memMB)),
                actionTitle: "Inspect Processes",
                actionTargetScreen: "system_processes"
            )
        } else if lower.contains("dup") {
            return AiChatMessage(
                isUser: false,
                text: "I can run an exact SHA-256 duplicate scan across your folders, skipping unique file sizes so only matching files are read.",
                actionTitle: "Open Duplicates Studio",
                actionTargetScreen: "files_duplicates"
            )
        } else if lower.contains("app") || lower.contains("unused") || lower.contains("docker") {
            guard available.contains(.apps), let biggest = installedApps.first else {
                return AiChatMessage(
                    isUser: false, text: isScanningApps ? "App Vault is measuring installed apps." : "Open App Vault to check installed apps and their sizes.",
                    actionTitle: "Open App Vault", actionTargetScreen: "system_apps"
                )
            }
            let unusedCount = installedApps.filter(\.isUnused90Days).count
            let biggestText = "\(biggest.name) (\(formatBytes(biggest.totalBytes)))"
            return AiChatMessage(
                isUser: false,
                text: "App Vault indexed \(installedApps.count) apps (\(unusedCount) unused 90d+). Largest real allocated footprint is \(biggestText).",
                actionTitle: "Open App Vault",
                actionTargetScreen: "system_apps"
            )
        } else if lower.contains("health") || lower.contains("ssd") || lower.contains("snapshot") || lower.contains("smart") {
            guard available.contains(.health) else {
                return AiChatMessage(
                    isUser: false, text: isCheckingHealth ? "Health checks are still running." : "Open Health to check the SSD and local snapshots.",
                    actionTitle: "Open Health Matrix", actionTargetScreen: "system_health"
                )
            }
            let healthSummary = "health score \(healthScore)/100"
            let ssdNote = ssdSmartSummary.isEmpty ? "" : " Storage: \(ssdSmartSummary)."
            return AiChatMessage(
                isUser: false,
                text: "System diagnostics: \(healthSummary), \(localSnapshots.count) local APFS snapshots.\(ssdNote)",
                actionTitle: "Open Health Matrix",
                actionTargetScreen: "system_health"
            )
        } else {
            var summary: [String] = []
            if available.contains(.volume) { summary.append("\(formatBytes(volume.freeBytes)) free on \(volume.name).") }
            if available.contains(.apps) { summary.append("\(installedApps.count) apps indexed.") }
            if available.contains(.health) { summary.append("Health score \(healthScore)/100.") }
            summary.append("Ask about caches, downloads, large files, duplicates, apps, or busy processes.")
            return AiChatMessage(
                isUser: false,
                text: summary.joined(separator: " "),
                actionTitle: "Open Disk Sunburst",
                actionTargetScreen: "storage_sunburst"
            )
        }
    }

    func showToast(_ msg: String) {
        statusToast = msg
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            if self.statusToast == msg { self.statusToast = nil }
        }
    }

    private func applyFastTelemetry(
        _ fast: (cpuPercent: Double, coreLoads: [Double], memUsedGB: Double, memTotalGB: Double, swapUsedMB: Double, diskIoMBs: Double)
    ) {
        let prevIo = ioHistory.last ?? fast.diskIoMBs
        let smoothedIo = ((prevIo * 0.35 + fast.diskIoMBs * 0.65) * 10.0).rounded() / 10.0
        let quantizedCpu = (fast.cpuPercent * 10.0).rounded() / 10.0
        let quantizedCores = fast.coreLoads.map { ($0 * 50.0).rounded() / 50.0 }

        if abs(cpuPercent - quantizedCpu) >= 0.1 { cpuPercent = quantizedCpu }
        if coreLoads != quantizedCores { coreLoads = quantizedCores }
        if abs(memUsedGB - fast.memUsedGB) >= 0.05 { memUsedGB = fast.memUsedGB }
        if memTotalGB != fast.memTotalGB { memTotalGB = fast.memTotalGB }
        if abs(swapUsedMB - fast.swapUsedMB) >= 1.0 { swapUsedMB = fast.swapUsedMB }
        if abs(diskIoMBs - smoothedIo) >= 0.1 { diskIoMBs = smoothedIo }
        ioHistory.append(smoothedIo)
        if ioHistory.count > 60 { ioHistory.removeFirst() }
        lastTelemetryTick = Date()
        if !didPersistTelemetryBaseline && fast.memTotalGB > 0 {
            didPersistTelemetryBaseline = true
            let baseline = TelemetryBaselineCachePayload(
                volume: volume,
                memTotalGB: fast.memTotalGB,
                coreCount: max(1, fast.coreLoads.count)
            )
            persistScreen(ScreenCacheRegistry.telemetryBaseline, payload: baseline)
        }
    }

    private func applyProcessSample(_ incoming: [LiveProcessRow]) {
        let stabilized = Self.stabilizeProcessList(previous: processes, incoming: incoming)
        if stabilized != processes {
            processes = stabilized
        }
    }

    private func startTelemetryLoop() {
        telemetryLoopTask?.cancel()
        processLoopTask?.cancel()

        guard activeScreen == "system_processes" else { return }
        telemetryLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                guard self.activeScreen == "system_processes" else { return }
                if !self.telemetryPaused {
                    let fast = await LiveSystemEngine.shared.sampleFastKernelTelemetry()
                    if !Task.isCancelled && !self.telemetryPaused && self.activeScreen == "system_processes" {
                        self.applyFastTelemetry(fast)
                    }
                }
                let intervalMs: UInt64 = UInt64(max(100, self.updateIntervalMs))
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }

        // Process table stream: calm >= 1.0 s cadence with anti-jitter hysteresis & zero-diff skipping
        processLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                guard self.activeScreen == "system_processes" else { return }
                if !self.telemetryPaused {
                    let procs = await LiveSystemEngine.shared.sampleProcessList()
                    if !Task.isCancelled && !self.telemetryPaused && self.activeScreen == "system_processes" {
                        self.applyProcessSample(procs)
                    }
                }
                let procMs: UInt64 = UInt64(max(1000, self.updateIntervalMs * 4))
                try? await Task.sleep(for: .milliseconds(procMs))
            }
        }
    }

    // MARK: - Pure-Ferro stdio_ndjson Process

    private func startFerroCore() {
        let binPath = resolveCoreBinaryPath()
        guard FileManager.default.isExecutableFile(atPath: binPath) else {
            bridgeConnected = false
            return
        }
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.arguments = ["--stdio"]
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { bridgeConnected = false; return }
        coreProc = proc
        stdinPipe = inPipe
        bridgeConnected = true

        let handle = outPipe.fileHandleForReading
        readerTask = Task { [weak self] in
            do {
                for try await line in handle.bytes.lines {
                    guard let self else { break }
                    self.consumeIrLine(line)
                }
            } catch {}
        }
    }

    func sendCommand(_ dict: [String: String]) {
        guard let handle = stdinPipe?.fileHandleForWriting,
              var data = try? JSONSerialization.data(withJSONObject: dict) else { return }
        data.append(0x0A)
        try? handle.write(contentsOf: data)
    }

    func consumeIrLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let env = try? JSONDecoder().decode(FerroRenderEnvelopeDTO.self, from: data) else { return }
        // Navigation is committed locally. Delayed core acknowledgements may describe an older tab.
        guard env.screen == activeScreen else { return }
        auditPassed = env.auditOk
    }

    private func resolveCoreBinaryPath() -> String {
        if let env = ProcessInfo.processInfo.environment["FERRO_CORE_BIN"],
           !env.isEmpty,
           FileManager.default.isExecutableFile(atPath: env) {
            return env
        }
        var candidates: [String] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("ferro-mangodisk-core").path)
        }
        if let execURL = Bundle.main.executableURL {
            let execDir = execURL.deletingLastPathComponent()
            candidates.append(execDir.appendingPathComponent("../Resources/ferro-mangodisk-core").standardizedFileURL.path)
            candidates.append(execDir.appendingPathComponent("../../../.build/ferro-mangodisk-core").standardizedFileURL.path)
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("../.build/ferro-mangodisk-core").standardizedFileURL.path)
        candidates.append(cwd.appendingPathComponent(".build/ferro-mangodisk-core").standardizedFileURL.path)
        candidates.append(cwd.appendingPathComponent("ferro-app/.build/ferro-mangodisk-core").standardizedFileURL.path)
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? candidates[0]
    }

    // MARK: - Pure Static Helpers

    nonisolated private static let dryRunHistoryLock = OSAllocatedUnfairLock()

    nonisolated static func makeUniqueReceiptId(prefix: String = "op") -> String {
        let ts = Int(Date().timeIntervalSince1970)
        let suffix = String(UUID().uuidString.prefix(8)).lowercased()
        return "\(prefix)_\(ts)_\(suffix)"
    }

    nonisolated static func deduplicateHistory(_ records: [OperationRecord]) -> [OperationRecord] {
        var seen = Set<String>()
        return records
            .sorted { $0.timestamp > $1.timestamp }
            .filter { seen.insert($0.id).inserted }
    }

    nonisolated static func encodeHistoryLedgerJSON(_ records: [OperationRecord]) throws -> Data {
        if records.isEmpty {
            return Data("[]\n".utf8)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(records)
    }

    nonisolated static func decodeHistoryLedgerJSON(_ data: Data) throws -> [OperationRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([OperationRecord].self, from: data)
    }

    nonisolated static func normalizeDeletionMode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered == "dry_run" || lowered == "dryrun" || lowered == "dry-run" {
            return "dry_run"
        }
        return trimmed.isEmpty ? "trash" : trimmed
    }

    nonisolated static func appendPersistedHistoryRecord(
        _ record: OperationRecord,
        to customURL: URL? = nil
    ) -> [OperationRecord] {
        dryRunHistoryLock.withLock {
            let fm = FileManager.default
            let url: URL
            if let customURL {
                url = customURL
            } else {
                url = AppFolders.current.support().appendingPathComponent("history.json")
            }
            var existing: [OperationRecord] = []
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([OperationRecord].self, from: data) {
                existing = decoded
            }
            existing.insert(record, at: 0)
            let deduped = Array(deduplicateHistory(existing).prefix(100))
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(deduped) {
                try? data.write(to: url, options: .atomic)
            }
            return deduped
        }
    }

    private static func loadPositiveInt(_ key: String, defaultValue: Int) -> Int {
        let stored = UserDefaults.standard.integer(forKey: key)
        return stored > 0 ? stored : defaultValue
    }

    private static func loadNonEmptyString(_ key: String, defaultValue: String) -> String {
        guard let stored = UserDefaults.standard.string(forKey: key), !stored.isEmpty else {
            return defaultValue
        }
        return stored
    }

    nonisolated static func isUserFacingMount(path: String, name: String) -> Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return false }
        let stdPath = URL(fileURLWithPath: trimmedPath).standardizedFileURL.path
        if stdPath == "/" { return true }

        let systemPrefixes = [
            "/System/Volumes/",
            "/private/var/",
            "/var/",
            "/tmp/",
            "/private/tmp/",
            "/dev/",
            "/net/",
            "/home/",
        ]
        if systemPrefixes.contains(where: { stdPath.hasPrefix($0) }) {
            return false
        }

        let leaf = URL(fileURLWithPath: stdPath).lastPathComponent.lowercased()
        let lowerName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if leaf.isEmpty || leaf.hasPrefix(".") || lowerName.hasPrefix(".") {
            return false
        }

        let ephemeralPrefixes = [
            "tmp-mount-",
            "com.apple.timemachine.",
            "com.apple.os.update-",
            "update-",
        ]
        if ephemeralPrefixes.contains(where: { leaf.hasPrefix($0) || lowerName.hasPrefix($0) }) {
            return false
        }

        let internalNames: Set<String> = [
            "recovery",
            "preboot",
            "update",
            "vm",
            "iscpreboot",
            "xarts",
            "hardware",
            "basesystem",
            "os x base system",
            "macos base system",
            "simulator",
            "macintosh hd - data",
        ]
        if internalNames.contains(leaf) || internalNames.contains(lowerName) {
            return false
        }

        return true
    }

    nonisolated static func filterUserFacingVolumes(_ volumes: [MountedVolumeOption]) -> [MountedVolumeOption] {
        var seen = Set<String>()
        return volumes.filter { vol in
            let std = URL(fileURLWithPath: vol.id).standardizedFileURL.path
            guard isUserFacingMount(path: std, name: vol.name) else { return false }
            return seen.insert(std).inserted
        }
    }

    nonisolated static func buildQuickScanScopes(
        home: String = NSHomeDirectory(),
        downloadsExists: Bool? = nil,
        mountedVolumes: [MountedVolumeOption]
    ) -> [ScanScopePreset] {
        let stdHome = URL(fileURLWithPath: home).standardizedFileURL.path
        let downloadsPath = URL(fileURLWithPath: stdHome).appendingPathComponent("Downloads").standardizedFileURL.path
        var presets: [ScanScopePreset] = [
            ScanScopePreset(id: stdHome, label: "Home (~)", detail: stdHome),
        ]
        var seen: Set<String> = [stdHome]

        let hasDownloads = downloadsExists ?? FileManager.default.fileExists(atPath: downloadsPath)
        if hasDownloads && seen.insert(downloadsPath).inserted {
            presets.append(ScanScopePreset(id: downloadsPath, label: "Downloads", detail: "~/Downloads"))
        }

        let filtered = filterUserFacingVolumes(mountedVolumes)
        var hasRoot = false
        for vol in filtered {
            let stdId = URL(fileURLWithPath: vol.id).standardizedFileURL.path
            if stdId == "/" { hasRoot = true }
            if seen.insert(stdId).inserted {
                presets.append(ScanScopePreset(id: stdId, label: vol.name, detail: stdId))
            }
        }
        if !hasRoot && seen.insert("/").inserted {
            presets.append(ScanScopePreset(id: "/", label: "Macintosh HD", detail: "/"))
        }
        return presets
    }

    nonisolated static func stepSelectionId(
        in orderedIds: [String],
        currentId: String?,
        delta: Int
    ) -> String? {
        guard !orderedIds.isEmpty else { return nil }
        let currentIndex = currentId.flatMap { orderedIds.firstIndex(of: $0) } ?? 0
        let clamped = max(0, min(orderedIds.count - 1, currentIndex + delta))
        return orderedIds[clamped]
    }

    nonisolated static func sortDuplicateClusters(_ clusters: [DuplicateCluster]) -> [DuplicateCluster] {
        let normalized = clusters.map { cluster -> DuplicateCluster in
            let sortedCopies = cluster.copies.sorted { lhs, rhs in
                if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
                if lhs.path != rhs.path { return lhs.path < rhs.path }
                return lhs.id < rhs.id
            }
            return DuplicateCluster(
                id: cluster.id,
                name: cluster.name,
                eachBytes: cluster.eachBytes,
                copies: sortedCopies
            )
        }

        return normalized.sorted { lhs, rhs in
            if lhs.wastedBytes != rhs.wastedBytes { return lhs.wastedBytes > rhs.wastedBytes }
            if lhs.eachBytes != rhs.eachBytes { return lhs.eachBytes > rhs.eachBytes }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            let lhsPath = lhs.copies.map(\.path).min() ?? ""
            let rhsPath = rhs.copies.map(\.path).min() ?? ""
            if lhsPath != rhsPath { return lhsPath < rhsPath }
            return lhs.id < rhs.id
        }
    }

    nonisolated static func keptCopyId(in cluster: DuplicateCluster, rule: String) -> String? {
        guard !cluster.copies.isEmpty else { return nil }
        let normalizedRule = rule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keeper: DuplicateCopy?
        switch normalizedRule {
        case "oldest":
            keeper = cluster.copies.min { lhs, rhs in
                if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
                if lhs.path.count != rhs.path.count { return lhs.path.count < rhs.path.count }
                if lhs.path != rhs.path { return lhs.path < rhs.path }
                return lhs.id < rhs.id
            }
        case "shortest":
            keeper = cluster.copies.min { lhs, rhs in
                if lhs.path.count != rhs.path.count { return lhs.path.count < rhs.path.count }
                if lhs.path != rhs.path { return lhs.path < rhs.path }
                if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
                return lhs.id < rhs.id
            }
        default:
            keeper = cluster.copies.min { lhs, rhs in
                if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
                if lhs.path.count != rhs.path.count { return lhs.path.count < rhs.path.count }
                if lhs.path != rhs.path { return lhs.path < rhs.path }
                return lhs.id < rhs.id
            }
        }
        return keeper?.id ?? cluster.copies[0].id
    }

    nonisolated static func removableCopyPaths(in cluster: DuplicateCluster, rule: String) -> [String] {
        guard cluster.copies.count >= 2, let kept = keptCopyId(in: cluster, rule: rule) else {
            return []
        }
        return cluster.copies.filter { $0.id != kept }.map(\.path)
    }

    static func resolveScanScope(_ scope: String) -> String {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if trimmed.isEmpty || lowered == "home" || trimmed == "~" {
            return NSHomeDirectory()
        }
        if lowered == "downloads" || trimmed == "~/Downloads" {
            return (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
        }
        return (trimmed as NSString).expandingTildeInPath
    }

    private static func sortFolderSlices(_ slices: [FolderSlice]) -> [FolderSlice] {
        slices.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    nonisolated static func sortInstalledApps(_ apps: [InstalledAppRecord]) -> [InstalledAppRecord] {
        apps.sorted { lhs, rhs in
            if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    nonisolated static func stabilizeProcessList(
        previous: [LiveProcessRow],
        incoming: [LiveProcessRow]
    ) -> [LiveProcessRow] {
        let quantized = incoming.map { row in
            LiveProcessRow(
                id: row.id,
                name: row.name,
                cpu: (row.cpu * 10.0).rounded() / 10.0,
                memMB: row.memMB >= 10.0 ? row.memMB.rounded() : ((row.memMB * 10.0).rounded() / 10.0),
                ioMBs: (row.ioMBs * 10.0).rounded() / 10.0,
                isProtected: row.isProtected,
                path: row.path,
                started: row.started
            )
        }
        guard !previous.isEmpty else {
            return quantized.sorted { $0.cpu == $1.cpu ? $0.id < $1.id : $0.cpu > $1.cpu }
        }

        var prevRank: [Int: Int] = [:]
        prevRank.reserveCapacity(previous.count)
        for (idx, row) in previous.enumerated() {
            prevRank[row.id] = idx
        }

        // Strict total order: 2% CPU / 0.5 MB/s IO hysteresis buckets preserve prior rank
        // for small fluctuations while letting genuine spikes jump immediately.
        func sortKey(_ row: LiveProcessRow) -> (Int, Int, Int, Int, Int) {
            let cpuBucket = Int((max(0, row.cpu) / 2.0).rounded(.down))
            let ioBucket = Int((max(0, row.ioMBs) / 0.5).rounded(.down))
            let negRank = prevRank[row.id].map { -$0 } ?? Int.min
            let memBucket = Int((max(0, row.memMB) / 32.0).rounded(.down))
            return (cpuBucket, ioBucket, negRank, memBucket, -row.id)
        }

        return quantized.sorted { sortKey($0) > sortKey($1) }
    }

    nonisolated static func formatDuplicateProgress(count: Int, detail: String) -> String {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return count > 0 ? "Indexed \(count.formatted()) files…" : "Indexing files…"
        }
        let lower = trimmed.lowercased()
        if lower.contains("getattrlistbulk")
            || lower.contains("darwin")
            || lower.contains("libproc")
            || lower.contains("sysctl")
            || lower.contains("pread")
        {
            if lower.contains("hash") {
                return count > 0 ? "Hashing \(count.formatted()) candidates…" : "Hashing candidates…"
            }
            return count > 0 ? "Indexed \(count.formatted()) files…" : "Indexing files…"
        }
        if lower.hasPrefix("hashing ") && lower.contains("size-matched files") {
            return trimmed.replacingOccurrences(of: "size-matched files", with: "candidates")
        }
        return trimmed
    }

    static func computeDailyTotals(
        from records: [OperationRecord],
        days: Int = 30,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [Int64] {
        guard days > 0 else { return [] }
        var buckets = Array(repeating: Int64(0), count: days)
        let todayStart = calendar.startOfDay(for: now)
        for rec in records {
            guard rec.cleanedBytes > 0 else { continue }
            let recDayStart = calendar.startOfDay(for: rec.timestamp)
            guard let dayOffset = calendar.dateComponents([.day], from: recDayStart, to: todayStart).day else { continue }
            if dayOffset >= 0 && dayOffset < days {
                let idx = (days - 1) - dayOffset
                buckets[idx] &+= rec.cleanedBytes
            }
        }
        return buckets
    }

    nonisolated static func reconcileLargeScanProgress(
        _ snapshot: ScanProgressSnapshot,
        items: [LargeFileItem],
        currentPath: String? = nil,
        isRunning: Bool
    ) -> ScanProgressSnapshot {
        let itemCount = Int64(items.count)
        let itemBytes = items.reduce(0 as Int64) { $0 + $1.bytes }
        let reconciledCount: Int64
        let reconciledBytes: Int64
        if items.isEmpty {
            reconciledCount = isRunning ? snapshot.matchingCount : 0
            reconciledBytes = isRunning ? snapshot.matchingBytes : 0
        } else {
            reconciledCount = max(itemCount, snapshot.matchingCount)
            reconciledBytes = max(itemBytes, snapshot.matchingBytes)
        }
        return ScanProgressSnapshot(
            filesChecked: snapshot.filesChecked,
            bytesScanned: snapshot.bytesScanned,
            elapsedSeconds: snapshot.elapsedSeconds,
            currentPath: isRunning ? (currentPath ?? snapshot.currentPath) : "",
            isRunning: isRunning,
            matchingCount: reconciledCount,
            matchingBytes: reconciledBytes
        )
    }

    nonisolated static func matchesLargeFileCategory(_ item: LargeFileItem, category: String) -> Bool {
        switch category {
        case "all", "":
            return true
        case "video":
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            let exts: Set<String> = ["mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv", "ts", "m2ts", "mpg", "mpeg", "prores", "r3d", "braw", "mxf"]
            if exts.contains(ext) { return true }
            let k = item.kind.lowercased()
            return k.contains("video") || k.contains("movie")
        case "archives":
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            let exts: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "lz4", "xip", "cab", "cpio", "tbz2", "txz"]
            if exts.contains(ext) { return true }
            return item.kind.lowercased().contains("archive")
        case "images":
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            let exts: Set<String> = ["dmg", "iso", "img", "sparseimage", "sparsebundle", "vhd", "vhdx", "vmdk", "vdi", "qcow2", "raw", "cdr", "toast", "ipsw", "utm"]
            if exts.contains(ext) { return true }
            return item.kind.lowercased().contains("disk image")
        case "models":
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            let exts: Set<String> = ["gguf", "ggml", "safetensors", "bin", "pt", "pth", "ckpt", "onnx", "mlmodel", "mlpackage", "mlmodelc", "weights", "h5", "pb", "tflite", "mlx", "npz"]
            if exts.contains(ext) { return true }
            let lowerPath = item.path.lowercased()
            return lowerPath.contains("/.ollama/models/")
                || lowerPath.contains("/ollama/models/")
                || lowerPath.contains("/huggingface/hub/")
                || lowerPath.contains("/.cache/huggingface/")
                || lowerPath.contains("/.lmstudio/models/")
                || lowerPath.contains("/lm-studio/models/")
                || lowerPath.contains("/mlx-community/")
        case "packages":
            let ext = URL(fileURLWithPath: item.path).pathExtension.lowercased()
            let exts: Set<String> = ["pkg", "mpkg", "app", "xcarchive", "framework", "bundle", "kext", "plugin", "photoslibrary", "fcpbundle", "logicx", "vmwarevm", "pvm", "deb", "rpm", "ipa", "apk"]
            if exts.contains(ext) { return true }
            let k = item.kind.lowercased()
            return k.contains("package") || k.contains("application") || k.contains("bundle") || k.contains("installer")
        default:
            return true
        }
    }

    nonisolated static func effectiveExcludedPaths(_ entries: [String], forRoot rootPath: String) -> [String] {
        let stdRoot = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL.path
        return entries.filter { raw in
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { return false }
            if entry.hasPrefix("/") || entry.hasPrefix("~") {
                let expanded = URL(fileURLWithPath: (entry as NSString).expandingTildeInPath, isDirectory: false).standardizedFileURL.path
                if expanded == stdRoot { return false }
                if expanded != "/" && stdRoot.hasPrefix(expanded + "/") { return false }
            }
            return true
        }
    }

    /// Your items and those of the whole Mac live in different launchd domains, where the same label can mean two programs.
    nonisolated static func enrichStartupItems(
        _ items: [StartupAgentCard], running: String, disabled: String, system: String
    ) -> [StartupAgentCard] {
        let own = (running: readLaunchctlRunningMap(running), disabled: readLaunchctlDisabledMap(disabled))
        let whole = (running: readLaunchctlServices(system), disabled: readLaunchctlDisabledMap(system))
        return items.map { item in
            let domain = item.isProtected ? whole : own
            var item = item
            item.enabled = domain.disabled[item.name].map { !$0 } ?? item.enabled
            item.pid = domain.running[item.name] ?? nil
            return item
        }
    }

    /// Reads `launchctl print system`, whose services are lines of process, last exit and label.
    nonisolated private static func readLaunchctlServices(_ out: String) -> [String: Int] {
        var map: [String: Int] = [:]
        var inServices = false
        for line in out.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text == "services = {" { inServices = true; continue }
            if inServices, text == "}" { break }
            guard inServices, let label = text.split(separator: "\t").last,
                  let pid = text.split(whereSeparator: \.isWhitespace).first.flatMap({ Int($0) }), pid > 0 else { continue }
            map[label.trimmingCharacters(in: .whitespaces)] = pid
        }
        return map
    }

    nonisolated private static func readLaunchctlRunningMap(_ out: String) -> [String: Int?] {
        var map: [String: Int?] = [:]
        for line in out.split(whereSeparator: \.isNewline).dropFirst() {
            let cols = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard cols.count == 3 else { continue }
            let pidField = cols[0].trimmingCharacters(in: .whitespaces)
            let label = String(cols[2]).trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { continue }
            let pid = Int(pidField)
            map[label] = pid
        }
        return map
    }

    nonisolated private static func readLaunchctlDisabledMap(_ out: String) -> [String: Bool] {
        var map: [String: Bool] = [:]
        for line in out.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\""), let arrowRange = trimmed.range(of: "\" => ") else { continue }
            let labelStart = trimmed.index(after: trimmed.startIndex)
            let label = String(trimmed[labelStart..<arrowRange.lowerBound])
            let state = trimmed[arrowRange.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
            if state == "disabled" || state == "true" {
                map[label] = true
            } else if state == "enabled" || state == "false" {
                map[label] = false
            }
        }
        return map
    }

    static func pillarFor(_ screen: String) -> String {
        switch screen {
        case "storage_cleanup", "storage_sunburst": return "storage"
        case "files_large", "files_duplicates": return "files"
        case "system_processes", "system_apps", "system_startup", "system_health": return "system"
        case "sentinel_overview", "sentinel_profiles", "sentinel_proposals", "sentinel_playbooks", "sentinel_activity": return "sentinel"
        case "activity_history": return "activity"
        case "ai_core": return "ai"
        default: return "settings"
        }
    }
}
