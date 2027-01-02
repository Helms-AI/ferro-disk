import FerroDiskAcp
import FerroDiskScanner
import Foundation

// MARK: - Per-Screen Cache Payloads

struct StorageCleanupCachePayload: Codable, Sendable {
    let volume: VolumeStats
    let strata: [StrataScanResult]
    let strataTargets: [String: [CleanupTargetItem]]
    let cleanupRuleCatalog: [CleanupRuleDescriptor]
    /// Missing in files from before risky places started unticked.
    var ticksFollowRisk: Bool?
}

struct DiskSunburstCachePayload: Codable, Sendable {
    let rootPath: String
    let slices: [FolderSlice]
}

struct FileRadarCachePayload: Codable, Sendable {
    let rootPath: String
    let minMB: Int
    let items: [LargeFileItem]
    let progress: ScanProgressSnapshot
}

struct DuplicatesCachePayload: Codable, Sendable {
    let rootPath: String
    let minKB: Int
    let clusters: [DuplicateCluster]
    let progressText: String
}

struct SavedDuplicateTotals: Codable, Sendable {
    let scope: FileScanScope
    let summary: DossierDuplicateSummary
}

struct AppVaultCachePayload: Codable, Sendable {
    let apps: [InstalledAppRecord]
}

struct BootTimelineCachePayload: Codable, Sendable {
    let agents: [StartupAgentCard]
}

struct HealthMatrixCachePayload: Codable, Sendable {
    let score: Int
    let tiles: [HealthDiagnosticTile]
    let localSnapshots: [String]
    let ssdSmartSummary: String
}

struct AiStudioCachePayload: Codable, Sendable {
    let devFootprintReport: DevFootprintReport?
    let messages: [AiChatMessage]
    let transportLabel: String
}

struct TelemetryBaselineCachePayload: Codable, Sendable {
    let volume: VolumeStats
    let memTotalGB: Double
    let coreCount: Int
}

struct VoiceCatalogCachePayload: Codable, Sendable {
    let profiles: [VoiceProfileEntry]
    let detectiveDirectives: VoiceDirectivesResult?
    let briefsDirectives: VoiceDirectivesResult?
}

// MARK: - Declarative Screen Cache Key Registry

enum ScreenCacheRegistry {
    static let storageCleanup = ScreenCacheKey<StorageCleanupCachePayload>(screenId: "storage_cleanup", schemaVersion: 1)
    static let diskSunburst = ScreenCacheKey<DiskSunburstCachePayload>(screenId: "storage_sunburst", schemaVersion: 1)
    static let fileRadar = ScreenCacheKey<FileRadarCachePayload>(screenId: "files_large", schemaVersion: 1)
    static let duplicateTotals = ScreenCacheKey<SavedDuplicateTotals>(screenId: "duplicate_totals")
    static let duplicates = ScreenCacheKey<DuplicatesCachePayload>(screenId: "files_duplicates", schemaVersion: 1)
    static let appVault = ScreenCacheKey<AppVaultCachePayload>(screenId: "system_apps", schemaVersion: 1)
    static let bootTimeline = ScreenCacheKey<BootTimelineCachePayload>(screenId: "system_startup", schemaVersion: 2)
    static let healthMatrix = ScreenCacheKey<HealthMatrixCachePayload>(screenId: "system_health", schemaVersion: 1)
    static let aiStudio = ScreenCacheKey<AiStudioCachePayload>(screenId: "ai_core", schemaVersion: 1)
    static let telemetryBaseline = ScreenCacheKey<TelemetryBaselineCachePayload>(screenId: "system_processes", schemaVersion: 1)
    static let voiceCatalog = ScreenCacheKey<VoiceCatalogCachePayload>(screenId: "voice_profiles", schemaVersion: 1)
}
