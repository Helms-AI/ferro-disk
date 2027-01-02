import CryptoKit
import Darwin
import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskIndexing
import FerroDiskScanner
import Foundation
import os

// MARK: - FerroDisk MCP Server (25 Tools + 5 Playbooks + Universal Harness Installer)

private let mcpServerVersion = BuildIdentity.version

private func writeJsonLine(_ object: [String: Any]) throws {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
        return
    }
    var line = data
    line.append(0x0A)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func respondResult(id: Any, result: [String: Any]) throws {
    try writeJsonLine([
        "jsonrpc": "2.0",
        "id": id,
        "result": result,
    ])
}

private func respondError(id: Any, code: Int, message: String) throws {
    try writeJsonLine([
        "jsonrpc": "2.0",
        "id": id,
        "error": [
            "code": code,
            "message": message,
        ],
    ])
}

private func toolTextResult(jsonObject: [String: Any], isError: Bool = false) -> [String: Any] {
    let text: String
    if JSONSerialization.isValidJSONObject(jsonObject),
       let data = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys]),
       let str = String(data: data, encoding: .utf8) {
        text = str
    } else {
        text = "{}"
    }
    return [
        "content": [
            [
                "type": "text",
                "text": text,
            ],
        ],
        "isError": isError,
    ]
}

private func expandUserPath(_ raw: String?) -> String {
    let home = NSHomeDirectory()
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        return home
    }
    if raw == "~" { return home }
    if raw.hasPrefix("~/") {
        return home + String(raw.dropFirst(1))
    }
    return URL(fileURLWithPath: raw).standardizedFileURL.path
}

// MARK: - Tool Definitions (11 Read-Only + 1 Plan + 3 Guarded Actions + 6 Sentinel = 21)

private func toolDefinitions() -> [[String: Any]] {
    let readOnlyHints: [String: Any] = [
        "readOnlyHint": true,
        "destructiveHint": false,
        "idempotentHint": true,
        "openWorldHint": false,
    ]
    let mutationHints: [String: Any] = [
        "readOnlyHint": false,
        "destructiveHint": true,
        "idempotentHint": false,
        "openWorldHint": false,
    ]
    let nonDestructiveActionHints: [String: Any] = [
        "readOnlyHint": false,
        "destructiveHint": false,
        "idempotentHint": true,
        "openWorldHint": false,
    ]

    return [
        [
            "name": "ferro_get_dossier",
            "description": "Read-only summary of root volume space, Full Disk Access status, top home directories, cached screen timestamps, and learned machine memory.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_drill_directory",
            "description": "Read-only fast Darwin bulk analysis of a directory returning largest child entries and totals.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Directory path to inspect (defaults to home directory)."],
                    "max_entries": ["type": "integer", "description": "Maximum child entries to return (1-100, default 25)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_scan_dev_footprints",
            "description": "Read-only audit of Git worktrees (safety-classified), rebuildable build outputs, containers/VMs, ML model weights, and Xcode caches.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "extra_roots": ["type": "array", "items": ["type": "string"], "description": "Optional additional developer root directories to scan."],
                    "min_mb": ["type": "integer", "description": "Minimum finding size in decimal MB (default 50)."],
                    "max_seconds": ["type": "number", "description": "Optional soft scan deadline in seconds (default 12.0)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_search_large_files",
            "description": "Read-only search for the largest files under a directory using Darwin bulk scanning.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Root directory to search (defaults to home directory)."],
                    "min_mb": ["type": "integer", "description": "Minimum file size in decimal MB (default 100)."],
                    "limit": ["type": "integer", "description": "Maximum files to return (1-100, default 25)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_find_duplicates",
            "description": "Read-only exact SHA-256 duplicate file finder using two-phase partial+full hashing. Never deletes files.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": ["type": "string", "description": "Directory path to scan (defaults to home directory)."],
                    "min_kb": ["type": "integer", "description": "Minimum file size in KB (default 200)."],
                    "limit": ["type": "integer", "description": "Maximum duplicate clusters to return (1-100, default 25)."],
                    "max_seconds": ["type": "number", "description": "Soft scan deadline in seconds (default 10.0)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_scan_cleanup_strata",
            "description": "Read-only measurement of standard macOS cleanup strata (dev_caches, system_caches, logs, xcode_derived).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "max_seconds": ["type": "number", "description": "Soft scan deadline in seconds (default 8.0)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_scan_apps_and_startup",
            "description": "Read-only inventory of installed /Applications bundles and LaunchAgents/LaunchDaemons startup items.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "scope": ["type": "string", "enum": ["apps", "startup", "both"], "description": "What to inspect (default both)."],
                    "limit": ["type": "integer", "description": "Maximum items per section (1-100, default 30)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_system_health",
            "description": "Read-only macOS health diagnostics: Full Disk Access read probe, Spotlight, APFS snapshots, FileVault, SSD SMART, swap pressure, and top processes.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_check_apfs_snapshots",
            "description": "Read-only inspection of local APFS Time Machine snapshots on the root volume.",
            "inputSchema": [
                "type": "object",
                "properties": [String: Any](),
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_operation_history",
            "description": "Read-only access to FerroDisk's verified cleanup and dry-run audit receipt ledger.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "integer", "description": "Maximum receipts to return (1-100, default 25)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_help",
            "description": "Structured help procedures, presets, playbooks, safety invariants, permissions guidance, and harness setup instructions.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "topic": ["type": "string", "description": "Topic: overview, low_disk_emergency, dev_cleanup, worktree_audit, duplicate_hunt, macos_permissions, harness_setup."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_plan_cleanup",
            "description": "Phase 1 of automated cleanup (read-only): builds a safety-verified plan with sizes, blocked items, and a single-use plan_token.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "preset": [
                        "type": "string",
                        "enum": CleanupPreset.allCases.map(\.rawValue),
                        "description": "Optional cleanup preset.",
                    ],
                    "paths": [
                        "type": "array",
                        "items": ["type": "string"],
                        "description": "Optional explicit file/directory paths to include.",
                    ],
                    "max_seconds": ["type": "number", "description": "Soft sizing deadline in seconds (default 8.0)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": readOnlyHints,
        ],
        [
            "name": "ferro_execute_cleanup",
            "description": "Phase 2 of automated cleanup: executes a prior plan_token. Defaults to dry_run=true; live macOS Trash move requires BOTH dry_run=false and confirm=true. Never permanently deletes files.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "plan_token": ["type": "string", "description": "Token returned by ferro_plan_cleanup."],
                    "dry_run": ["type": "boolean", "description": "When true (default), simulates cleanup and logs a Dry Run receipt."],
                    "confirm": ["type": "boolean", "description": "Must be explicitly true when dry_run=false to move items to macOS Trash."],
                ],
                "required": ["plan_token"],
                "additionalProperties": false,
            ],
            "annotations": mutationHints,
        ],
        [
            "name": "ferro_maintenance_action",
            "description": "Safe macOS maintenance & permission helpers: verify_permissions, open_fda_settings, flush_dns, or thin_local_snapshots_dry_run.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["flush_dns", "verify_permissions", "open_fda_settings", "thin_local_snapshots_dry_run"],
                        "description": "Maintenance action to perform.",
                    ],
                ],
                "required": ["action"],
                "additionalProperties": false,
            ],
            "annotations": nonDestructiveActionHints,
        ],
        [
            "name": "ferro_memory_manage",
            "description": "Read or update FerroDisk's on-device Machine Memory (summary, growth_hotspots, mark_keep, mark_prefer_clean).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": [
                        "type": "string",
                        "enum": ["summary", "growth_hotspots", "mark_keep", "mark_prefer_clean"],
                        "description": "Memory operation to run.",
                    ],
                    "path": ["type": "string", "description": "Target path (required for mark_keep and mark_prefer_clean)."],
                    "label": ["type": "string", "description": "Optional human label for the path."],
                ],
                "required": ["action"],
                "additionalProperties": false,
            ],
            "annotations": nonDestructiveActionHints,
        ],
    ] + SentinelMcpTools.toolDefinitions() + [IndexServiceMcpTool.definition()]
}

// MARK: - Subprocess & Hashing Helpers

private func runCommand(executable: String, args: [String], timeoutSeconds: Double = 5.0) -> (exitCode: Int32, stdout: String) {
    let proc = Process()
    let outPipe = Pipe()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = args
    proc.standardOutput = outPipe
    proc.standardError = FileHandle.nullDevice
    do {
        try proc.run()
    } catch {
        return (-1, "")
    }
    let dataBox = OSAllocatedUnfairLock<Data>(initialState: Data())
    let readGroup = DispatchGroup()
    readGroup.enter()
    let handle = outPipe.fileHandleForReading
    DispatchQueue.global(qos: .utility).async {
        let captured = handle.readDataToEndOfFile()
        dataBox.withLock { $0 = captured }
        readGroup.leave()
    }
    let sem = DispatchSemaphore(value: 0)
    proc.terminationHandler = { _ in sem.signal() }
    if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
        proc.terminate()
        usleep(50_000)
        if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
        return (-1, "")
    }
    _ = readGroup.wait(timeout: .now() + 0.5)
    let text = dataBox.withLock { String(data: $0, encoding: .utf8) ?? "" }
    return (proc.terminationStatus, text)
}

private func sha256Hex(ofPath path: String, partialOnly: Bool, fileSize: Int64) -> String? {
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else {
        return nil
    }
    defer { close(fd) }

    var hasher = SHA256()
    let chunkSize = 64 * 1024
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 8)
    defer { buffer.deallocate() }

    if partialOnly && fileSize > Int64(chunkSize * 2) {
        let head = read(fd, buffer, chunkSize)
        if head > 0 {
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: head))
        }
        let tailOffset = fileSize - Int64(chunkSize)
        let tail = pread(fd, buffer, chunkSize, tailOffset)
        if tail > 0 {
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: tail))
        }
    } else {
        while true {
            let n = read(fd, buffer, chunkSize)
            if n <= 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: n))
        }
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

private struct McpHistoryRecord: Codable, Sendable {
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

private func readHistoryRecords(limit: Int) -> [[String: Any]] {
    let url = CleanupPlanTokenStore.defaultHistoryURL()
    guard let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode([McpHistoryRecord].self, from: data) else {
        return []
    }
    let iso = ISO8601DateFormatter()
    return decoded
        .sorted { $0.timestamp > $1.timestamp }
        .prefix(limit)
        .map { rec in
            [
                "id": rec.id,
                "timestamp": iso.string(from: rec.timestamp),
                "title": rec.title,
                "scope": rec.scope,
                "reclaimed_bytes": rec.reclaimedBytes,
                "reclaimed_label": MangoByteFormat.format(rec.reclaimedBytes),
                "item_count": rec.itemCount,
                "free_before_bytes": rec.freeBeforeBytes,
                "free_after_bytes": rec.freeAfterBytes,
                "status": rec.status,
            ]
        }
}

private func readCachedScreenSummary() -> [String: String] {
    let cacheDir = AppFolders.current.support().appendingPathComponent("screen-cache", isDirectory: true)
    guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
        return [:]
    }
    let iso = ISO8601DateFormatter()
    var result: [String: String] = [:]
    for url in files where url.pathExtension == "json" {
        let key = url.deletingPathExtension().lastPathComponent
        if let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            result[key] = iso.string(from: mtime)
        }
    }
    return result
}

private struct McpToolArgs: Sendable {
    let path: String?
    let paths: [String]
    let maxEntries: Int
    let extraRoots: [String]
    let minMB: Int
    let minKB: Int
    let maxSeconds: Double
    let limit: Int
    let scope: String
    let topic: String
    let preset: String?
    let planToken: String?
    let dryRun: Bool
    let confirm: Bool
    let action: String
    let label: String?

    init(from dict: [String: Any]) {
        self.path = dict["path"] as? String
        self.paths = (dict["paths"] as? [String]) ?? []
        self.maxEntries = max(1, min(100, (dict["max_entries"] as? NSNumber)?.intValue ?? 25))
        self.extraRoots = (dict["extra_roots"] as? [String]) ?? []
        self.minMB = max(0, (dict["min_mb"] as? NSNumber)?.intValue ?? 50)
        self.minKB = max(1, (dict["min_kb"] as? NSNumber)?.intValue ?? 200)
        self.maxSeconds = max(1.0, min(60.0, (dict["max_seconds"] as? NSNumber)?.doubleValue ?? 10.0))
        self.limit = max(1, min(100, (dict["limit"] as? NSNumber)?.intValue ?? 25))
        self.scope = (dict["scope"] as? String) ?? "both"
        self.topic = (dict["topic"] as? String) ?? "overview"
        self.preset = dict["preset"] as? String
        self.planToken = dict["plan_token"] as? String
        self.dryRun = (dict["dry_run"] as? Bool) ?? true
        self.confirm = (dict["confirm"] as? Bool) ?? false
        self.action = (dict["action"] as? String) ?? ""
        self.label = dict["label"] as? String
    }
}

private func loadKeepSuppressedPaths() async -> [String] {
    let store = MachineMemoryStore()
    let snap = await store.load()
    return snap.preferences.filter { $0.sentiment == .keep }.map(\.path)
}

// MARK: - Tool Dispatcher

@MainActor
private func handleToolCall(name: String, args: McpToolArgs) async -> [String: Any] {
    switch name {
    case "ferro_get_dossier":
        let vol = VolumeSpaceReader.read(atPath: "/", fallbackName: "Macintosh HD")
        let home = NSHomeDirectory()
        let homeNames = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
            .prefix(24)
        let memoryStore = MachineMemoryStore()
        _ = await memoryStore.load()
        let memorySummary = await memoryStore.renderDossierSummary()
        let memorySnap = await memoryStore.snapshot()
        let fdaGranted = FerroSafetyPolicy.hasFullDiskAccess(homeDirectory: home)
        // Built in parts, because Xcode 26.3 gives up on one large nested literal.
        let freeBytes = vol?.availableBytes ?? 0
        let usedBytes = vol?.usedBytes ?? 0
        let volume: [String: Any] = [
            "name": vol?.name ?? "Macintosh HD",
            "total_bytes": vol?.totalBytes ?? 0,
            "free_bytes": freeBytes,
            "used_bytes": usedBytes,
            "free_label": MangoByteFormat.format(freeBytes),
            "used_label": MangoByteFormat.format(usedBytes),
        ]
        let machineMemory: [String: Any] = [
            "observed_scan_count": memorySnap.observedScanCount,
            "discovered_dev_roots_count": memorySnap.discoveredDevRoots.count,
            "preferences_count": memorySnap.preferences.count,
            "learned_rules_count": memorySnap.learnedRules.count,
            "summary": memorySummary,
        ]
        let payload: [String: Any] = [
            "read_only": true,
            "full_disk_access_granted": fdaGranted,
            "volume": volume,
            "home_path": home,
            "home_directories": Array(homeNames),
            "cached_screens": readCachedScreenSummary(),
            "machine_memory": machineMemory,
        ]
        return toolTextResult(jsonObject: payload)

    case "ferro_drill_directory":
        let path = expandUserPath(args.path)
        let maxEntries = args.maxEntries
        // Ask a running service for its latest results first.
        _ = try? await IndexServiceClient().save()
        if let snap = VolumeIndexSnapshotStore.loadSnapshot(forPath: path),
           let listing = snap.directChildren(atPath: path) {
            let ageSeconds = max(0, Int(Date().timeIntervalSince1970 - snap.capturedAtEpoch))
            let children: [[String: Any]] = listing.children
                .prefix(maxEntries)
                .map { child in
                    [
                        "name": child.name,
                        "path": child.path,
                        "bytes": child.bytes,
                        "size_label": MangoByteFormat.format(child.bytes),
                        "file_count": child.fileCount,
                        "dir_count": child.dirCount,
                        "restricted_count": child.restrictedCount,
                        "is_directory": child.isDirectory,
                    ]
                }
            return toolTextResult(jsonObject: [
                "read_only": true,
                "source": "live_index",
                "snapshot_age_seconds": ageSeconds,
                "partial": false,
                "root_path": listing.rootPath,
                "total_bytes": listing.totalBytes,
                "total_label": MangoByteFormat.format(listing.totalBytes),
                "file_count": listing.fileCount,
                "dir_count": listing.dirCount,
                "restricted_count": listing.restrictedCount,
                "skipped_count": 0,
                "children": children,
            ])
        }
        let drillDeadline = CFAbsoluteTimeGetCurrent() + min(args.maxSeconds, 6.0)
        let result = DarwinBulkScanner.analyzeDirectory(
            atPath: path,
            isCancelled: { CFAbsoluteTimeGetCurrent() >= drillDeadline }
        )
        let wasPartial = CFAbsoluteTimeGetCurrent() >= drillDeadline
        let children: [[String: Any]] = result.children
            .sorted { $0.bytes > $1.bytes }
            .prefix(maxEntries)
            .map { child in
                [
                    "name": child.name,
                    "path": child.path,
                    "bytes": child.bytes,
                    "size_label": MangoByteFormat.format(child.bytes),
                    "file_count": child.fileCount,
                    "dir_count": child.dirCount,
                    "is_directory": child.isDirectory,
                ]
            }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "source": "live_scan",
            "partial": wasPartial,
            "root_path": result.rootPath,
            "total_bytes": result.totals.bytes,
            "total_label": MangoByteFormat.format(result.totals.bytes),
            "file_count": result.totals.fileCount,
            "dir_count": result.totals.dirCount,
            "skipped_count": result.totals.skippedCount,
            "children": children,
        ])

    case "ferro_scan_dev_footprints":
        let options = DevFootprintScanOptions(
            homeDirectory: NSHomeDirectory(),
            extraRoots: args.extraRoots,
            minBytes: Int64(args.minMB) * 1_000_000,
            maxDepth: 5,
            gitTimeoutSeconds: 2.0,
            includeWellKnownLocations: args.extraRoots.isEmpty,
            scanDefaultRoots: args.extraRoots.isEmpty,
            maxScanSeconds: args.maxSeconds
        )
        let report = DevFootprintDetective.scan(options: options)
        let items: [[String: Any]] = report.findings.prefix(40).map { f in
            [
                "label": f.label,
                "path": f.path,
                "category": f.category.rawValue,
                "safety": f.safety.rawValue,
                "risk_label": f.safety.riskLabel,
                "can_propose_cleanup": f.canProposeCleanup,
                "allocated_bytes": f.allocatedBytes,
                "size_label": MangoByteFormat.format(f.allocatedBytes),
                "stale_days": f.staleDays,
                "impact_score": f.impactScore,
                "reason": f.reason,
                "rebuild_hint": f.rebuildHint,
            ]
        }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "duration_ms": report.durationMs,
            "total_findings": report.findings.count,
            "reclaimable_count": report.reclaimableCount,
            "protected_count": report.protectedCount,
            "reclaimable_bytes": report.reclaimableBytes,
            "reclaimable_label": MangoByteFormat.format(report.reclaimableBytes),
            "findings": items,
        ])

    case "ferro_search_large_files":
        let path = expandUserPath(args.path)
        let minMB = max(1, args.minMB)
        let minBytes = MangoByteFormat.decimalMegabytes(minMB)
        let limit = args.limit
        let iso = ISO8601DateFormatter()
        // Ask a running service for its latest results first.
        _ = try? await IndexServiceClient().save()
        if let snap = VolumeIndexSnapshotStore.loadSnapshot(forPath: path),
           minBytes >= snap.config.largeFileThresholdBytes,
           let indexed = snap.largeFiles(under: path, minimumBytes: minBytes, includeHidden: true, limit: limit) {
            let ageSeconds = max(0, Int(Date().timeIntervalSince1970 - snap.capturedAtEpoch))
            let totalBytes = indexed.reduce(0 as Int64) { $0 + $1.bytes }
            let items: [[String: Any]] = indexed.map { file in
                [
                    "name": file.name,
                    "path": file.path,
                    "bytes": file.bytes,
                    "size_label": MangoByteFormat.format(file.bytes),
                    "modified_iso": iso.string(from: file.modifiedDate),
                ]
            }
            return toolTextResult(jsonObject: [
                "read_only": true,
                "source": "live_index",
                "snapshot_age_seconds": ageSeconds,
                "root_path": path,
                "min_mb": minMB,
                "total_matching_count": indexed.count,
                "total_matching_bytes": totalBytes,
                "files_checked": snap.stats().totalFiles,
                "items": items,
            ])
        }
        let searchDeadline = CFAbsoluteTimeGetCurrent() + min(args.maxSeconds, 6.0)
        let result = DarwinBulkScanner.scanLargeFiles(
            rootPath: path,
            minimumBytes: minBytes,
            includeHidden: true,
            maxReturnedItems: limit,
            isCancelled: { CFAbsoluteTimeGetCurrent() >= searchDeadline },
            onProgress: nil
        )
        let items: [[String: Any]] = result.items.prefix(limit).map { file in
            [
                "name": file.name,
                "path": file.path,
                "bytes": file.bytes,
                "size_label": MangoByteFormat.format(file.bytes),
                "modified_iso": iso.string(from: file.modifiedAt),
            ]
        }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "source": "live_scan",
            "root_path": path,
            "min_mb": minMB,
            "total_matching_count": result.totalMatchingCount,
            "total_matching_bytes": result.totalMatchingBytes,
            "files_checked": result.filesChecked,
            "items": items,
        ])

    case "ferro_find_duplicates":
        let path = expandUserPath(args.path)
        let minBytes = Int64(args.minKB) * 1024
        let deadline = CFAbsoluteTimeGetCurrent() + min(args.maxSeconds, 12.0)
        let bucketSource: String
        let buckets: [Int64: [DuplicateCandidateFile]]
        // Ask a running service for its latest results first.
        _ = try? await IndexServiceClient().save()
        if let snap = VolumeIndexSnapshotStore.loadSnapshot(forPath: path),
           minBytes >= snap.config.duplicateMinBytes,
           let indexedBuckets = snap.duplicateSizeBuckets(under: path, minimumBytes: minBytes, includeHidden: true) {
            bucketSource = "live_index"
            buckets = indexedBuckets.mapValues { list in
                list.map { DuplicateCandidateFile(path: $0.path, bytes: $0.bytes, modifiedAt: $0.modifiedDate) }
            }
        } else {
            bucketSource = "live_scan"
            buckets = DarwinBulkScanner.collectDuplicateSizeBuckets(
                rootPath: path,
                minimumBytes: minBytes,
                isCancelled: { CFAbsoluteTimeGetCurrent() >= deadline }
            )
        }
        let iso = ISO8601DateFormatter()
        var clusters: [(wasted: Int64, dict: [String: Any])] = []

        for (size, files) in buckets.sorted(by: { $0.key > $1.key }) {
            if CFAbsoluteTimeGetCurrent() >= deadline { break }
            var byPartial: [String: [DuplicateCandidateFile]] = [:]
            for f in files {
                if CFAbsoluteTimeGetCurrent() >= deadline { break }
                if let pHash = sha256Hex(ofPath: f.path, partialOnly: true, fileSize: size) {
                    byPartial[pHash, default: []].append(f)
                }
            }
            for (_, pGroup) in byPartial where pGroup.count >= 2 {
                var byFull: [String: [DuplicateCandidateFile]] = [:]
                for f in pGroup {
                    if CFAbsoluteTimeGetCurrent() >= deadline { break }
                    if let fHash = sha256Hex(ofPath: f.path, partialOnly: false, fileSize: size) {
                        byFull[fHash, default: []].append(f)
                    }
                }
                for (hash, exactGroup) in byFull where exactGroup.count >= 2 {
                    let wasted = size * Int64(exactGroup.count - 1)
                    let sampleName = URL(fileURLWithPath: exactGroup[0].path).lastPathComponent
                    let copies: [[String: Any]] = exactGroup.map { copy in
                        [
                            "path": copy.path,
                            "bytes": copy.bytes,
                            "modified_iso": iso.string(from: copy.modifiedAt),
                        ]
                    }
                    clusters.append((wasted, [
                        "sha256": hash,
                        "name": sampleName,
                        "each_bytes": size,
                        "wasted_bytes": wasted,
                        "wasted_label": MangoByteFormat.format(wasted),
                        "copy_count": exactGroup.count,
                        "copies": copies,
                    ]))
                }
            }
        }
        clusters.sort { $0.wasted > $1.wasted }
        let limited = clusters.prefix(args.limit)
        let totalWasted = clusters.reduce(0 as Int64) { $0 + $1.wasted }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "source": bucketSource,
            "root_path": path,
            "min_kb": args.minKB,
            "partial": CFAbsoluteTimeGetCurrent() >= deadline,
            "cluster_count": clusters.count,
            "total_wasted_bytes": totalWasted,
            "total_wasted_label": MangoByteFormat.format(totalWasted),
            "clusters": limited.map(\.dict),
        ])

    case "ferro_scan_cleanup_strata":
        let home = NSHomeDirectory()
        let deadline = CFAbsoluteTimeGetCurrent() + min(args.maxSeconds, 10.0)
        let strataPresets: [CleanupPreset] = [.devCaches, .systemCaches, .logs, .xcodeDerived]
        var strataOut: [[String: Any]] = []
        var grandTotal: Int64 = 0

        for preset in strataPresets {
            let candidates = CleanupPlanTokenStore.discoverPresetCandidates(preset, homeDirectory: home, maxScanSeconds: 2.0)
            var presetBytes: Int64 = 0
            var presetFiles: Int64 = 0
            var targets: [[String: Any]] = []
            for cand in candidates {
                if CFAbsoluteTimeGetCurrent() >= deadline { break }
                let totals = DarwinBulkScanner.measureTree(
                    atPath: cand.path,
                    purpose: .cleanup,
                    isCancelled: { CFAbsoluteTimeGetCurrent() >= deadline }
                )
                presetBytes += totals.bytes
                presetFiles += totals.fileCount
                targets.append([
                    "label": cand.label,
                    "path": cand.path,
                    "bytes": totals.bytes,
                    "size_label": MangoByteFormat.format(totals.bytes),
                    "file_count": totals.fileCount,
                    "risk_label": cand.riskLabel,
                ])
            }
            targets.sort { ($0["bytes"] as? Int64 ?? 0) > ($1["bytes"] as? Int64 ?? 0) }
            grandTotal += presetBytes
            strataOut.append([
                "preset": preset.rawValue,
                "title": preset.displayTitle,
                "risk_label": preset.riskLabel,
                "bytes": presetBytes,
                "size_label": MangoByteFormat.format(presetBytes),
                "file_count": presetFiles,
                "target_count": targets.count,
                "top_targets": Array(targets.prefix(10)),
            ])
        }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "total_bytes": grandTotal,
            "total_label": MangoByteFormat.format(grandTotal),
            "strata": strataOut,
        ])

    case "ferro_scan_apps_and_startup":
        let fm = FileManager.default
        let includeApps = args.scope == "apps" || args.scope == "both"
        let includeStartup = args.scope == "startup" || args.scope == "both"
        var appsOut: [[String: Any]] = []
        var startupOut: [[String: Any]] = []

        if includeApps, let appNames = try? fm.contentsOfDirectory(atPath: "/Applications") {
            let apps = appNames.filter { $0.hasSuffix(".app") }.sorted().prefix(args.limit)
            for appName in apps {
                let appPath = "/Applications/\(appName)"
                let infoPlistPath = "\(appPath)/Contents/Info.plist"
                let plist = NSDictionary(contentsOfFile: infoPlistPath)
                let bundleId = (plist?["CFBundleIdentifier"] as? String) ?? ""
                let version = (plist?["CFBundleShortVersionString"] as? String) ?? ""
                appsOut.append([
                    "name": String(appName.dropLast(4)),
                    "path": appPath,
                    "bundle_id": bundleId,
                    "version": version,
                ])
            }
        }
        if includeStartup {
            let home = NSHomeDirectory()
            let dirs: [(String, String)] = [
                ("\(home)/Library/LaunchAgents", "user_agent"),
                ("/Library/LaunchAgents", "global_agent"),
                ("/Library/LaunchDaemons", "system_daemon"),
            ]
            for (dir, stage) in dirs {
                guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for f in files.filter({ $0.hasSuffix(".plist") }).sorted() {
                    if startupOut.count >= args.limit { break }
                    let full = "\(dir)/\(f)"
                    let plist = NSDictionary(contentsOfFile: full)
                    let label = (plist?["Label"] as? String) ?? f
                    let disabled = (plist?["Disabled"] as? Bool) ?? false
                    startupOut.append([
                        "label": label,
                        "path": full,
                        "stage": stage,
                        "enabled": !disabled,
                        "protected": stage == "system_daemon",
                    ])
                }
            }
        }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "apps_count": appsOut.count,
            "apps": appsOut,
            "startup_count": startupOut.count,
            "startup_items": startupOut,
        ])

    case "ferro_system_health":
        let home = NSHomeDirectory()
        let fdaGranted = FerroSafetyPolicy.hasFullDiskAccess(homeDirectory: home)
        let spCmd = runCommand(executable: "/usr/bin/mdutil", args: ["-s", "/"], timeoutSeconds: 4.0)
        let spOk = spCmd.stdout.lowercased().contains("indexing enabled")
        let fvCmd = runCommand(executable: "/usr/bin/fdesetup", args: ["status"], timeoutSeconds: 4.0)
        let fvOk = fvCmd.stdout.contains("FileVault is On")
        let snapCmd = runCommand(executable: "/usr/bin/tmutil", args: ["listlocalsnapshots", "/"], timeoutSeconds: 4.0)
        let snaps = snapCmd.stdout.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.contains("com.apple.TimeMachine.") }
        let psCmd = runCommand(executable: "/bin/ps", args: ["-axo", "pid,pcpu,rss,comm", "-r"], timeoutSeconds: 4.0)
        let topProcs = psCmd.stdout
            .split(separator: "\n")
            .dropFirst()
            .prefix(8)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        return toolTextResult(jsonObject: [
            "read_only": true,
            "full_disk_access_granted": fdaGranted,
            "spotlight_enabled": spOk,
            "filevault_enabled": fvOk,
            "apfs_snapshot_count": snaps.count,
            "apfs_snapshots": snaps,
            "top_processes": Array(topProcs),
        ])

    case "ferro_check_apfs_snapshots":
        let cmd = runCommand(executable: "/usr/bin/tmutil", args: ["listlocalsnapshots", "/"], timeoutSeconds: 5.0)
        let snapshots = cmd.stdout
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains("com.apple.TimeMachine.") || $0.hasPrefix("20") }
        return toolTextResult(jsonObject: [
            "read_only": true,
            "exit_code": cmd.exitCode,
            "snapshot_count": snapshots.count,
            "snapshots": snapshots,
        ])

    case "ferro_operation_history":
        let records = readHistoryRecords(limit: args.limit)
        return toolTextResult(jsonObject: [
            "read_only": true,
            "count": records.count,
            "records": records,
        ])

    case "ferro_help":
        return toolTextResult(jsonObject: McpPlaybooks.helpPayload(topic: args.topic))

    case "ferro_plan_cleanup":
        let parsedPreset = args.preset.flatMap { CleanupPreset(rawValue: $0) }
        if parsedPreset == nil && args.paths.isEmpty {
            return toolTextResult(jsonObject: ["error": "Provide a valid preset or non-empty paths array."], isError: true)
        }
        let keepPaths = await loadKeepSuppressedPaths()
        let plan = await CleanupPlanTokenStore.shared.createPlan(
            preset: parsedPreset,
            explicitPaths: args.paths,
            homeDirectory: NSHomeDirectory(),
            keepSuppressedPaths: keepPaths,
            maxScanSeconds: args.maxSeconds
        )
        let itemsJson: [[String: Any]] = plan.items.map { item in
            [
                "path": item.path,
                "label": item.label,
                "bytes": item.bytes,
                "size_label": MangoByteFormat.format(item.bytes),
                "file_count": item.fileCount,
                "risk_label": item.riskLabel,
                "reason": item.reason,
            ]
        }
        let blockedJson: [[String: Any]] = plan.blocked.map { b in
            ["path": b.path, "reason": b.reason]
        }
        let iso = ISO8601DateFormatter()
        return toolTextResult(jsonObject: [
            "read_only": true,
            "plan_token": plan.planToken,
            "expires_at": iso.string(from: plan.expiresAt),
            "preset": plan.preset ?? "explicit",
            "title": plan.title,
            "total_bytes": plan.totalBytes,
            "total_label": MangoByteFormat.format(plan.totalBytes),
            "total_files": plan.totalFiles,
            "eligible_count": plan.items.count,
            "blocked_count": plan.blocked.count,
            "items": itemsJson,
            "blocked": blockedJson,
            "next_step": "Call ferro_execute_cleanup with plan_token and dry_run=true to preview, or dry_run=false and confirm=true after explicit user approval.",
        ])

    case "ferro_execute_cleanup":
        guard let token = args.planToken, !token.isEmpty else {
            return toolTextResult(jsonObject: ["error": "Missing required plan_token."], isError: true)
        }
        let keepPaths = await loadKeepSuppressedPaths()
        do {
            let outcome = try await CleanupPlanTokenStore.shared.consumeAndExecute(
                planToken: token,
                dryRun: args.dryRun,
                confirm: args.confirm,
                homeDirectory: NSHomeDirectory(),
                keepSuppressedPaths: keepPaths,
                historyFileURL: nil
            )
            if !outcome.dryRun && outcome.movedCount > 0 {
                let store = MachineMemoryStore()
                for path in outcome.movedPaths {
                    let label = URL(fileURLWithPath: path).lastPathComponent
                    _ = await store.recordDecision(path: path, label: label, scope: outcome.scope, approved: true, isProtected: false)
                }
            }
            return toolTextResult(jsonObject: [
                "receipt_id": outcome.receiptId,
                "dry_run": outcome.dryRun,
                "title": outcome.title,
                "scope": outcome.scope,
                "status": outcome.status,
                "moved_count": outcome.movedCount,
                "failed_count": outcome.failedCount,
                "reclaimed_bytes": outcome.reclaimedBytes,
                "reclaimed_label": MangoByteFormat.format(outcome.reclaimedBytes),
                "free_before_bytes": outcome.freeBeforeBytes,
                "free_after_bytes": outcome.freeAfterBytes,
                "moved_paths": outcome.movedPaths,
                "failed_paths": outcome.failedPaths.map { ["path": $0.path, "reason": $0.reason] },
            ])
        } catch {
            return toolTextResult(jsonObject: ["error": error.localizedDescription], isError: true)
        }

    case "ferro_maintenance_action":
        switch args.action {
        case "verify_permissions":
            let granted = FerroSafetyPolicy.hasFullDiskAccess()
            return toolTextResult(jsonObject: [
                "action": "verify_permissions",
                "full_disk_access_granted": granted,
                "message": granted
                    ? "Full Disk Access is active."
                    : "Full Disk Access is limited. Grant access in System Settings -> Privacy & Security -> Full Disk Access.",
            ])
        case "open_fda_settings":
            let cmd = runCommand(executable: "/usr/bin/open", args: ["x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"], timeoutSeconds: 4.0)
            return toolTextResult(jsonObject: [
                "action": "open_fda_settings",
                "opened": cmd.exitCode == 0,
            ])
        case "flush_dns":
            let cmd = runCommand(executable: "/usr/bin/dscacheutil", args: ["-flushcache"], timeoutSeconds: 5.0)
            return toolTextResult(jsonObject: [
                "action": "flush_dns",
                "exit_code": cmd.exitCode,
                "succeeded": cmd.exitCode == 0,
            ])
        case "thin_local_snapshots_dry_run":
            let cmd = runCommand(executable: "/usr/bin/tmutil", args: ["listlocalsnapshots", "/"], timeoutSeconds: 5.0)
            let snaps = cmd.stdout.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.contains("com.apple.TimeMachine.") }
            return toolTextResult(jsonObject: [
                "action": "thin_local_snapshots_dry_run",
                "dry_run": true,
                "snapshot_count": snaps.count,
                "snapshots": snaps,
                "note": "No snapshots were deleted. Run `tmutil deletelocalsnapshots <date>` explicitly if you want to remove one.",
            ])
        default:
            return toolTextResult(jsonObject: ["error": "Unknown maintenance action: \(args.action)"], isError: true)
        }

    case "ferro_memory_manage":
        let store = MachineMemoryStore()
        _ = await store.load()
        switch args.action {
        case "summary":
            let summary = await store.renderDossierSummary()
            let snap = await store.snapshot()
            return toolTextResult(jsonObject: [
                "action": "summary",
                "observed_scan_count": snap.observedScanCount,
                "preferences_count": snap.preferences.count,
                "learned_rules_count": snap.learnedRules.count,
                "summary": summary,
            ])
        case "growth_hotspots":
            let hotspots = await store.computeGrowthHotspots(minDeltaBytes: 50_000_000)
            let items: [[String: Any]] = hotspots.prefix(20).map { spot in
                [
                    "label": spot.label,
                    "path": spot.path,
                    "delta_bytes": spot.deltaBytes,
                    "delta_label": MangoByteFormat.format(spot.deltaBytes),
                    "bytes_per_day": spot.bytesPerDay,
                ]
            }
            return toolTextResult(jsonObject: [
                "action": "growth_hotspots",
                "count": items.count,
                "hotspots": items,
            ])
        case "mark_keep", "mark_prefer_clean":
            guard let rawPath = args.path, !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return toolTextResult(jsonObject: ["error": "path is required for \(args.action)"], isError: true)
            }
            let expanded = expandUserPath(rawPath)
            let lbl = args.label ?? URL(fileURLWithPath: expanded).lastPathComponent
            let approved = (args.action == "mark_prefer_clean")
            let isProtected = FerroSafetyPolicy.blockReason(for: expanded) != nil
            let snap = await store.recordDecision(
                path: expanded,
                label: lbl.isEmpty ? expanded : lbl,
                scope: "mcp",
                approved: approved,
                isProtected: isProtected
            )
            return toolTextResult(jsonObject: [
                "action": args.action,
                "path": expanded,
                "preferences_count": snap.preferences.count,
                "learned_rules_count": snap.learnedRules.count,
            ])
        default:
            return toolTextResult(jsonObject: ["error": "Unknown memory action: \(args.action)"], isError: true)
        }

    default:
        return toolTextResult(jsonObject: ["error": "Unknown tool: \(name)"], isError: true)
    }
}

// MARK: - CLI Subcommands (`install`, `uninstall`, `status`, `serve`)

private func printJson(_ value: Encodable) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

private func runCliSubcommandIfRequested() -> Bool {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else { return false }
    let asJson = args.contains("--json")
    let dryRun = args.contains("--dry-run")

    func flagValue(_ flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    if AppFolders.current.isPreview, cmd == "install" || cmd == "uninstall" {
        fputs("\(BuildIdentity.name) leaves the normal app's command and harness entries alone. Use the normal FerroDisk to change them.\n", stderr)
        exit(1)
    }

    switch cmd {
    case "serve":
        return false

    case "install":
        let registrar = HarnessMcpRegistrar()
        let currentExec = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let sourceURL = flagValue("--binary").map { URL(fileURLWithPath: expandUserPath($0)) } ?? currentExec
        do {
            let installedURL = try registrar.installBinary(from: sourceURL, dryRun: dryRun)
            let report = registrar.registerAllDetected(binaryPath: installedURL.path, dryRun: dryRun)
            if asJson {
                printJson(report)
            } else {
                print("Installed \(installedURL.path)")
                print("Registered \(report.registeredCount)/\(report.detectedCount) detected harnesses:")
                for r in report.results where r.detected {
                    let badge = r.registered ? "OK" : "ERR"
                    let note = r.error ?? r.action
                    print("  [\(badge)] \(r.displayName) (\(r.id)): \(note)")
                }
            }
            exit(0)
        } catch {
            fputs("install failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }

    case "uninstall":
        let registrar = HarnessMcpRegistrar()
        let report = registrar.unregisterAll(dryRun: dryRun)
        if asJson {
            printJson(report)
        } else {
            print("Unregistered ferrodisk from harness configs:")
            for r in report.results where r.action != "absent" {
                print("  \(r.displayName) (\(r.id)): \(r.action)")
            }
        }
        exit(0)

    case "status":
        let registrar = HarnessMcpRegistrar()
        let report = registrar.status()
        if asJson {
            printJson(report)
        } else {
            print("ferrodisk-mcp v\(mcpServerVersion) (25 tools, 5 playbooks)")
            print("Binary: \(report.installedBinaryPath)")
            print("Registered: \(report.registeredCount)/\(report.detectedCount) detected harnesses")
            for r in report.results where r.detected || r.registered {
                let state = r.registered ? (r.commandMatches ? "REGISTERED" : "OUTDATED") : "MISSING"
                print("  [\(state)] \(r.displayName) (\(r.id)) -> \(r.configPath)")
            }
        }
        exit(0)

    case "--version", "-v", "version":
        print("ferrodisk-mcp \(mcpServerVersion)")
        exit(0)

    case "--help", "-h", "help":
        print("""
        ferrodisk-mcp v\(mcpServerVersion) — Universal macOS Disk & Cleanup MCP Server (25 tools, 5 playbooks)

        Usage:
          ferrodisk-mcp [serve]                            Run MCP JSON-RPC 2.0 server over stdio
          ferrodisk-mcp install [--binary PATH] [--dry-run] [--json]
                                                           Install to ~/.local/bin & register across all detected harnesses
          ferrodisk-mcp uninstall [--dry-run] [--json]     Remove ferrodisk from all harness MCP configs
          ferrodisk-mcp status [--json]                    Show registration status across detected harnesses
        """)
        exit(0)

    default:
        return false
    }
}

@main
@MainActor
struct FerroDiskMcpMain {
    static func main() async {
        if runCliSubcommandIfRequested() { return }

        // A client may disappear between a request and its response.
        // Limit broken-pipe handling to the server's output descriptor.
        _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
        do {
            try await serve()
        } catch {
            let failure = error as NSError
            let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError ?? failure
            if cause.domain != NSPOSIXErrorDomain || cause.code != EPIPE { exit(EXIT_FAILURE) }
        }
    }

    private static func serve() async throws {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let method = message["method"] as? String else {
                continue
            }

            let rpcId = message["id"]
            switch method {
            case "initialize":
                guard let rpcId else { continue }
                try respondResult(id: rpcId, result: [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [
                        "tools": ["listChanged": false],
                        "prompts": ["listChanged": false],
                    ],
                    "serverInfo": [
                        "name": "ferrodisk-mcp",
                        "version": mcpServerVersion,
                    ],
                ])

            case "notifications/initialized", "notifications/cancelled":
                continue

            case "ping":
                guard let rpcId else { continue }
                try respondResult(id: rpcId, result: [:])

            case "tools/list":
                guard let rpcId else { continue }
                try respondResult(id: rpcId, result: [
                    "tools": toolDefinitions(),
                ])

            case "tools/call":
                guard let rpcId else { continue }
                let params = (message["params"] as? [String: Any]) ?? [:]
                guard let toolName = params["name"] as? String, !toolName.isEmpty else {
                    try respondError(id: rpcId, code: -32602, message: "Missing tool name")
                    continue
                }
                let rawArgsDict = (params["arguments"] as? [String: Any]) ?? [:]
                let toolResult: [String: Any]
                if toolName == IndexServiceMcpTool.name {
                    let (payload, isErr) = await IndexServiceMcpTool.handle(
                        action: rawArgsDict["action"] as? String ?? "",
                        priority: rawArgsDict["priority"] as? String,
                        volume: rawArgsDict["volume"] as? String
                    )
                    toolResult = toolTextResult(jsonObject: payload, isError: isErr)
                } else if SentinelMcpTools.toolNames.contains(toolName) {
                    let sArgs = SentinelMcpArgs(from: rawArgsDict)
                    let (payload, isErr) = await SentinelMcpTools.handle(name: toolName, args: sArgs)
                    toolResult = toolTextResult(jsonObject: payload, isError: isErr)
                } else {
                    let args = McpToolArgs(from: rawArgsDict)
                    toolResult = await handleToolCall(name: toolName, args: args)
                }
                try respondResult(id: rpcId, result: toolResult)

            case "prompts/list":
                guard let rpcId else { continue }
                try respondResult(id: rpcId, result: [
                    "prompts": McpPlaybooks.promptsListJson(),
                ])

            case "prompts/get":
                guard let rpcId else { continue }
                let params = (message["params"] as? [String: Any]) ?? [:]
                guard let promptName = params["name"] as? String, !promptName.isEmpty else {
                    try respondError(id: rpcId, code: -32602, message: "Missing prompt name")
                    continue
                }
                let rawArgs = (params["arguments"] as? [String: Any]) ?? [:]
                var strArgs: [String: String] = [:]
                for (k, v) in rawArgs {
                    if let s = v as? String { strArgs[k] = s }
                    else { strArgs[k] = String(describing: v) }
                }
                if let result = McpPlaybooks.promptGetResult(name: promptName, arguments: strArgs) {
                    try respondResult(id: rpcId, result: result)
                } else {
                    try respondError(id: rpcId, code: -32602, message: "Unknown prompt: \(promptName)")
                }

            default:
                if let rpcId {
                    try respondError(id: rpcId, code: -32601, message: "Method not found: \(method)")
                }
            }
        }
    }
}
