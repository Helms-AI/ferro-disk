import Darwin
import Foundation

// MARK: - Shared Protected-Path Safety Policy & Full Disk Access Probe

public enum FerroSafetyPolicy {
    private static let protectedPrefixes: [String] = [
        "/System",
        "/usr",
        "/bin",
        "/sbin",
        "/Library/Apple",
        "/private/var/db",
        "/var/db",
        "/private/var/vm",
        "/var/vm",
    ]

    public static func isSystemPath(_ path: String) -> Bool {
        protectedPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    public static func blockReason(
        for rawPath: String,
        homeDirectory: String = NSHomeDirectory(),
        keepSuppressedPaths: [String] = []
    ) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Path is empty"
        }

        let expanded: String
        if trimmed == "~" {
            expanded = homeDirectory
        } else if trimmed.hasPrefix("~/") {
            expanded = homeDirectory + String(trimmed.dropFirst(1))
        } else {
            expanded = trimmed
        }

        let url = URL(fileURLWithPath: expanded)
        let std = url.standardizedFileURL.path
        let resolved = url.resolvingSymlinksInPath().path
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        let stdDownloads = URL(fileURLWithPath: stdHome).appendingPathComponent("Downloads").standardizedFileURL.path
        let stdTrash = URL(fileURLWithPath: stdHome).appendingPathComponent(".Trash").standardizedFileURL.path

        for candidate in [std, resolved] {
            if candidate == "/" {
                return "Root filesystem cannot be removed"
            }
            if candidate == "/Applications" {
                return "/Applications root cannot be removed"
            }
            if candidate == stdHome {
                return "Home directory root cannot be removed"
            }
            if candidate == stdDownloads {
                return "Downloads root folder cannot be removed automatically"
            }
            if candidate == stdTrash {
                return "Trash root folder cannot be removed directly"
            }
            if isSystemPath(candidate) {
                return "Protected macOS system path"
            }
        }

        let normalizedKeep = keepSuppressedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        if normalizedKeep.contains(where: { std == $0 || std.hasPrefix($0 + "/") || resolved == $0 || resolved.hasPrefix($0 + "/") }) {
            return "Marked as Keep in on-device Machine Memory"
        }

        if !FileManager.default.fileExists(atPath: std) {
            return "Path does not exist on disk"
        }
        return nil
    }

    /// Real read probe for macOS Full Disk Access (stronger than a directory `stat`).
    public static func hasFullDiskAccess(homeDirectory: String = NSHomeDirectory()) -> Bool {
        let tccPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(tccPath, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        let probes = [
            "\(homeDirectory)/Library/Mail",
            "\(homeDirectory)/Library/Safari",
            "\(homeDirectory)/Library/Messages",
        ]
        var sawExistingProbe = false
        for probe in probes {
            var st = stat()
            if lstat(probe, &st) == 0 {
                sawExistingProbe = true
                if let dir = opendir(probe) {
                    closedir(dir)
                    return true
                }
            }
        }
        if sawExistingProbe {
            return false
        }
        return FileManager.default.isReadableFile(atPath: "/Library/Application Support/com.apple.TCC")
    }
}

// MARK: - Automated Cleanup Presets

public enum CleanupPreset: String, Codable, Sendable, CaseIterable {
    case devCaches = "dev_caches"
    case systemCaches = "system_caches"
    case logs = "logs"
    case xcodeDerived = "xcode_derived"
    case staleMergedWorktrees = "stale_merged_worktrees"
    case buildArtifacts = "build_artifacts"
    case safeSweep = "safe_sweep"

    public var displayTitle: String {
        switch self {
        case .devCaches: return "Developer & Build Caches"
        case .systemCaches: return "User App Caches"
        case .logs: return "Diagnostic & App Logs"
        case .xcodeDerived: return "Xcode DerivedData & Archives"
        case .staleMergedWorktrees: return "Stale Merged Git Worktrees"
        case .buildArtifacts: return "Rebuildable Project Build Artifacts"
        case .safeSweep: return "Safe Cleanup Sweep"
        }
    }

    public var riskLabel: String {
        switch self {
        case .devCaches, .logs, .buildArtifacts, .safeSweep: return "Safe"
        case .systemCaches, .staleMergedWorktrees: return "Recoverable"
        case .xcodeDerived: return "Caution"
        }
    }

    public var summary: String {
        switch self {
        case .devCaches: return "Xcode DerivedData, CoreSimulator Caches, Cargo, Homebrew, npm, pnpm, uv, and pip caches."
        case .systemCaches: return "Rebuildable subdirectories inside ~/Library/Caches."
        case .logs: return "Rotated user application and diagnostic logs under ~/Library/Logs."
        case .xcodeDerived: return "Xcode DerivedData and Archives (verify you do not need archived dSYMs)."
        case .staleMergedWorktrees: return "Only clean, merged, non-primary Git worktrees verified by DevFootprintDetective."
        case .buildArtifacts: return "Rebuildable target/, .build/, node_modules/, .next/, dist/, and .venv/ outputs."
        case .safeSweep: return "Combined safe sweep of developer caches, user logs, and rebuildable build artifacts."
        }
    }
}

// MARK: - Two-Phase Plan & Execution Contracts

public struct PlannedCleanupItem: Codable, Sendable, Equatable {
    public let path: String
    public let label: String
    public let bytes: Int64
    public let fileCount: Int64
    public let riskLabel: String
    public let reason: String

    public init(
        path: String,
        label: String,
        bytes: Int64,
        fileCount: Int64,
        riskLabel: String,
        reason: String
    ) {
        self.path = path
        self.label = label
        self.bytes = max(0, bytes)
        self.fileCount = max(0, fileCount)
        self.riskLabel = riskLabel
        self.reason = reason
    }
}

public struct BlockedCleanupItem: Codable, Sendable, Equatable {
    public let path: String
    public let reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

public struct CleanupPlanRecord: Codable, Sendable {
    public let planToken: String
    public let createdAt: Date
    public let expiresAt: Date
    public let preset: String?
    public let title: String
    public let items: [PlannedCleanupItem]
    public let blocked: [BlockedCleanupItem]
    public let totalBytes: Int64
    public let totalFiles: Int64

    public init(
        planToken: String,
        createdAt: Date,
        expiresAt: Date,
        preset: String?,
        title: String,
        items: [PlannedCleanupItem],
        blocked: [BlockedCleanupItem],
        totalBytes: Int64,
        totalFiles: Int64
    ) {
        self.planToken = planToken
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.preset = preset
        self.title = title
        self.items = items
        self.blocked = blocked
        self.totalBytes = totalBytes
        self.totalFiles = totalFiles
    }
}

public struct CleanupExecutionOutcome: Codable, Sendable {
    public let receiptId: String
    public let dryRun: Bool
    public let title: String
    public let scope: String
    public let movedCount: Int
    public let failedCount: Int
    public let reclaimedBytes: Int64
    public let freeBeforeBytes: Int64
    public let freeAfterBytes: Int64
    public let movedPaths: [String]
    public let failedPaths: [BlockedCleanupItem]
    public let status: String

    public init(
        receiptId: String,
        dryRun: Bool,
        title: String,
        scope: String,
        movedCount: Int,
        failedCount: Int,
        reclaimedBytes: Int64,
        freeBeforeBytes: Int64,
        freeAfterBytes: Int64,
        movedPaths: [String],
        failedPaths: [BlockedCleanupItem],
        status: String
    ) {
        self.receiptId = receiptId
        self.dryRun = dryRun
        self.title = title
        self.scope = scope
        self.movedCount = movedCount
        self.failedCount = failedCount
        self.reclaimedBytes = reclaimedBytes
        self.freeBeforeBytes = freeBeforeBytes
        self.freeAfterBytes = freeAfterBytes
        self.movedPaths = movedPaths
        self.failedPaths = failedPaths
        self.status = status
    }
}

public enum CleanupPlanError: Error, Equatable, Sendable, LocalizedError {
    case invalidOrExpiredToken
    case confirmationRequired
    case emptyPlan

    public var errorDescription: String? {
        switch self {
        case .invalidOrExpiredToken:
            return "Plan token is invalid, expired, or has already been executed. Call ferro_plan_cleanup first."
        case .confirmationRequired:
            return "Live Trash execution requires both dry_run=false and confirm=true."
        case .emptyPlan:
            return "Cleanup plan contains no eligible paths to process."
        }
    }
}

/// Wire-compatible receipt struct matching `OperationRecord` in `FerroDisk`.
private struct HistoryReceiptEntry: Codable, Sendable {
    let id: String
    let timestamp: Date
    let title: String
    let scope: String
    let reclaimedBytes: Int64
    let itemCount: Int
    let freeBeforeBytes: Int64
    let freeAfterBytes: Int64
    let status: String
}

// MARK: - Two-Phase Plan Token Store

public actor CleanupPlanTokenStore {
    public static let shared = CleanupPlanTokenStore()

    private let ttlSeconds: TimeInterval
    private var activePlans: [String: CleanupPlanRecord] = [:]

    public init(ttlSeconds: TimeInterval = 600) {
        self.ttlSeconds = max(30, ttlSeconds)
    }

    public func createPlan(
        preset: CleanupPreset?,
        explicitPaths: [String],
        homeDirectory: String = NSHomeDirectory(),
        keepSuppressedPaths: [String] = [],
        maxScanSeconds: Double = 8.0
    ) -> CleanupPlanRecord {
        pruneExpired()

        var candidates: [(path: String, label: String, riskLabel: String, reason: String)] = []
        if let preset {
            candidates.append(contentsOf: Self.discoverPresetCandidates(
                preset,
                homeDirectory: homeDirectory,
                maxScanSeconds: maxScanSeconds
            ))
        }
        for raw in explicitPaths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let label = URL(fileURLWithPath: trimmed).lastPathComponent
            candidates.append((
                path: trimmed,
                label: label.isEmpty ? trimmed : label,
                riskLabel: "Explicit",
                reason: "Explicitly requested path verified against safety guards."
            ))
        }

        var seen = Set<String>()
        var planned: [PlannedCleanupItem] = []
        var blocked: [BlockedCleanupItem] = []
        var totalBytes: Int64 = 0
        var totalFiles: Int64 = 0
        let deadline = CFAbsoluteTimeGetCurrent() + max(1.0, maxScanSeconds)

        for cand in candidates {
            let expanded: String
            if cand.path == "~" {
                expanded = homeDirectory
            } else if cand.path.hasPrefix("~/") {
                expanded = homeDirectory + String(cand.path.dropFirst(1))
            } else {
                expanded = cand.path
            }
            let stdPath = URL(fileURLWithPath: expanded).standardizedFileURL.path
            guard seen.insert(stdPath).inserted else { continue }

            if let reason = FerroSafetyPolicy.blockReason(
                for: stdPath,
                homeDirectory: homeDirectory,
                keepSuppressedPaths: keepSuppressedPaths
            ) {
                blocked.append(BlockedCleanupItem(path: stdPath, reason: reason))
                continue
            }

            let totals = DarwinBulkScanner.measureTree(
                atPath: stdPath,
                purpose: .cleanup,
                isCancelled: { CFAbsoluteTimeGetCurrent() >= deadline }
            )
            planned.append(PlannedCleanupItem(
                path: stdPath,
                label: cand.label,
                bytes: totals.bytes,
                fileCount: totals.fileCount,
                riskLabel: cand.riskLabel,
                reason: cand.reason
            ))
            totalBytes += totals.bytes
            totalFiles += totals.fileCount
        }

        planned.sort { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.path < rhs.path
        }

        let now = Date()
        let token = "plan_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased())"
        let title = preset?.displayTitle ?? "Targeted Cleanup Plan"
        let record = CleanupPlanRecord(
            planToken: token,
            createdAt: now,
            expiresAt: now.addingTimeInterval(ttlSeconds),
            preset: preset?.rawValue,
            title: title,
            items: planned,
            blocked: blocked,
            totalBytes: totalBytes,
            totalFiles: totalFiles
        )
        activePlans[token] = record
        return record
    }

    public func consumeAndExecute(
        planToken: String,
        dryRun: Bool = true,
        confirm: Bool = false,
        homeDirectory: String = NSHomeDirectory(),
        keepSuppressedPaths: [String] = [],
        historyFileURL: URL? = nil
    ) throws -> CleanupExecutionOutcome {
        pruneExpired()
        guard let plan = activePlans[planToken] else {
            throw CleanupPlanError.invalidOrExpiredToken
        }
        guard !plan.items.isEmpty else {
            throw CleanupPlanError.emptyPlan
        }
        if !dryRun && !confirm {
            throw CleanupPlanError.confirmationRequired
        }

        let volBefore = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")?.availableBytes ?? 0
        let receiptPrefix = dryRun ? "dry" : "mcp"
        let receiptId = "\(receiptPrefix)_\(Int(Date().timeIntervalSince1970))_\(String(UUID().uuidString.prefix(8)).lowercased())"
        let scope = plan.preset ?? "explicit"

        if dryRun {
            let outcome = CleanupExecutionOutcome(
                receiptId: receiptId,
                dryRun: true,
                title: "MCP Cleanup Preview · \(plan.title)",
                scope: scope,
                movedCount: plan.items.count,
                failedCount: plan.blocked.count,
                reclaimedBytes: plan.totalBytes,
                freeBeforeBytes: volBefore,
                freeAfterBytes: volBefore,
                movedPaths: plan.items.map(\.path),
                failedPaths: plan.blocked,
                status: "Dry Run"
            )
            Self.appendHistoryReceipt(
                HistoryReceiptEntry(
                    id: outcome.receiptId,
                    timestamp: Date(),
                    title: outcome.title,
                    scope: outcome.scope,
                    reclaimedBytes: outcome.reclaimedBytes,
                    itemCount: outcome.movedCount,
                    freeBeforeBytes: outcome.freeBeforeBytes,
                    freeAfterBytes: outcome.freeAfterBytes,
                    status: outcome.status
                ),
                to: historyFileURL
            )
            return outcome
        }

        // Consume token before mutating so replay is impossible even if one item errors.
        activePlans.removeValue(forKey: planToken)

        let fm = FileManager.default
        var movedPaths: [String] = []
        var failedPaths: [BlockedCleanupItem] = []
        var reclaimedBytes: Int64 = 0

        for item in plan.items {
            if let reason = FerroSafetyPolicy.blockReason(
                for: item.path,
                homeDirectory: homeDirectory,
                keepSuppressedPaths: keepSuppressedPaths
            ) {
                failedPaths.append(BlockedCleanupItem(path: item.path, reason: reason))
                continue
            }
            do {
                let url = URL(fileURLWithPath: item.path)
                try fm.trashItem(at: url, resultingItemURL: nil)
                movedPaths.append(item.path)
                reclaimedBytes += item.bytes
            } catch {
                failedPaths.append(BlockedCleanupItem(path: item.path, reason: error.localizedDescription))
            }
        }

        let volAfter = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")?.availableBytes ?? volBefore
        let status = failedPaths.isEmpty ? "Completed" : (movedPaths.isEmpty ? "Failed" : "Partial")
        let outcome = CleanupExecutionOutcome(
            receiptId: receiptId,
            dryRun: false,
            title: "MCP Cleanup · \(plan.title)",
            scope: scope,
            movedCount: movedPaths.count,
            failedCount: failedPaths.count,
            reclaimedBytes: reclaimedBytes,
            freeBeforeBytes: volBefore,
            freeAfterBytes: volAfter,
            movedPaths: movedPaths,
            failedPaths: failedPaths,
            status: status
        )
        Self.appendHistoryReceipt(
            HistoryReceiptEntry(
                id: outcome.receiptId,
                timestamp: Date(),
                title: outcome.title,
                scope: outcome.scope,
                reclaimedBytes: outcome.reclaimedBytes,
                itemCount: outcome.movedCount,
                freeBeforeBytes: outcome.freeBeforeBytes,
                freeAfterBytes: outcome.freeAfterBytes,
                status: outcome.status
            ),
            to: historyFileURL
        )
        return outcome
    }

    public static func defaultHistoryURL(homeDirectory: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent("Library/Application Support/FerroDisk/history.json")
    }

    private func pruneExpired() {
        let now = Date()
        activePlans = activePlans.filter { $0.value.expiresAt > now }
    }

    private static func appendHistoryReceipt(_ receipt: HistoryReceiptEntry, to customURL: URL?) {
        let fm = FileManager.default
        let url = customURL ?? defaultHistoryURL()
        var existing: [HistoryReceiptEntry] = []
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([HistoryReceiptEntry].self, from: data) {
            existing = decoded
        }
        existing.insert(receipt, at: 0)
        var seen = Set<String>()
        let deduped = Array(existing.sorted { $0.timestamp > $1.timestamp }.filter { seen.insert($0.id).inserted }.prefix(100))
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(deduped) {
            try? encoded.write(to: url, options: .atomic)
        }
    }

    // MARK: - Preset Candidate Discovery

    public static func discoverPresetCandidates(
        _ preset: CleanupPreset,
        homeDirectory: String = NSHomeDirectory(),
        maxScanSeconds: Double = 6.0
    ) -> [(path: String, label: String, riskLabel: String, reason: String)] {
        let fm = FileManager.default
        func existing(_ rel: String, _ label: String, _ risk: String, _ reason: String) -> (path: String, label: String, riskLabel: String, reason: String)? {
            let full = "\(homeDirectory)/\(rel)"
            return fm.fileExists(atPath: full) ? (full, label, risk, reason) : nil
        }

        switch preset {
        case .devCaches:
            return [
                existing("Library/Developer/Xcode/DerivedData", "Xcode DerivedData", "Safe", "Rebuildable Xcode build cache"),
                existing("Library/Developer/CoreSimulator/Caches", "CoreSimulator Caches", "Safe", "Rebuildable simulator runtime cache"),
                existing(".cargo/registry/cache", "Cargo Registry Cache", "Safe", "Redownloadable Rust crate cache"),
                existing("Library/Caches/Homebrew", "Homebrew Cache", "Safe", "Redownloadable Homebrew bottle cache"),
                existing(".npm/_cacache", "npm Cache", "Safe", "Redownloadable npm tarball cache"),
                existing("Library/Caches/pnpm", "pnpm Cache", "Safe", "Redownloadable pnpm cache"),
                existing(".cache/uv", "uv Cache", "Safe", "Redownloadable Python uv cache"),
                existing("Library/Caches/pip", "pip Cache", "Safe", "Redownloadable Python pip wheel cache"),
                existing(".gradle/caches", "Gradle Cache", "Safe", "Redownloadable Gradle cache"),
            ].compactMap { $0 }

        case .xcodeDerived:
            return [
                existing("Library/Developer/Xcode/DerivedData", "Xcode DerivedData", "Safe", "Rebuildable Xcode build cache"),
                existing("Library/Developer/Xcode/Archives", "Xcode Archives", "Caution", "Old release archives; verify dSYMs are backed up"),
            ].compactMap { $0 }

        case .logs:
            let logsRoot = "\(homeDirectory)/Library/Logs"
            guard let children = try? fm.contentsOfDirectory(atPath: logsRoot) else { return [] }
            return children.prefix(32).map { name in
                ("\(logsRoot)/\(name)", name, "Safe", "User application or diagnostic log")
            }

        case .systemCaches:
            let cachesRoot = "\(homeDirectory)/Library/Caches"
            guard let children = try? fm.contentsOfDirectory(atPath: cachesRoot) else { return [] }
            return children
                .filter { !$0.hasPrefix("com.apple.") }
                .prefix(40)
                .map { name in
                    ("\(cachesRoot)/\(name)", name, "Recoverable", "Third-party user application cache")
                }

        case .staleMergedWorktrees:
            let options = DevFootprintScanOptions(
                homeDirectory: homeDirectory,
                extraRoots: [],
                minBytes: 10_000_000,
                maxDepth: 5,
                gitTimeoutSeconds: 2.0,
                includeWellKnownLocations: false,
                scanDefaultRoots: true,
                maxScanSeconds: maxScanSeconds
            )
            let report = DevFootprintDetective.scan(options: options)
            return report.findings
                .filter { $0.category == .worktree && $0.safety == .mergedCleanWorktree && $0.canProposeCleanup }
                .prefix(25)
                .map { ($0.path, $0.label, $0.safety.riskLabel, $0.reason) }

        case .buildArtifacts:
            let options = DevFootprintScanOptions(
                homeDirectory: homeDirectory,
                extraRoots: [],
                minBytes: 50_000_000,
                maxDepth: 5,
                gitTimeoutSeconds: 1.5,
                includeWellKnownLocations: false,
                scanDefaultRoots: true,
                maxScanSeconds: maxScanSeconds
            )
            let report = DevFootprintDetective.scan(options: options)
            return report.findings
                .filter { $0.category == .buildArtifact && $0.canProposeCleanup }
                .prefix(25)
                .map { ($0.path, $0.label, $0.safety.riskLabel, $0.reason) }

        case .safeSweep:
            var combined: [(path: String, label: String, riskLabel: String, reason: String)] = []
            combined.append(contentsOf: discoverPresetCandidates(.devCaches, homeDirectory: homeDirectory, maxScanSeconds: maxScanSeconds / 2))
            combined.append(contentsOf: discoverPresetCandidates(.logs, homeDirectory: homeDirectory, maxScanSeconds: 1.0))
            combined.append(contentsOf: discoverPresetCandidates(.buildArtifacts, homeDirectory: homeDirectory, maxScanSeconds: maxScanSeconds / 2))
            return combined
        }
    }
}
