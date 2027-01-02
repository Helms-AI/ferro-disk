import FerroDiskIdentity
import Foundation

// MARK: - Structured Help Topics & Automated Cleanup Playbooks (MCP Prompts)

enum McpPlaybooks {
    struct PromptArgSpec {
        let name: String
        let description: String
        let required: Bool
    }

    struct PromptSpec {
        let name: String
        let description: String
        let arguments: [PromptArgSpec]
    }

    static let allPrompts: [PromptSpec] = [
        PromptSpec(
            name: "ferro_low_disk_rescue",
            description: "Step-by-step low-disk rescue procedure: diagnose gap, scan safe caches & dev footprints, preview cleanup plan, execute safely via Trash after confirmation.",
            arguments: [
                PromptArgSpec(name: "target_free_gb", description: "Target free disk space in GB (optional, e.g. 50).", required: false),
            ]
        ),
        PromptSpec(
            name: "ferro_dev_environment_cleanup",
            description: "Audit Git worktrees, Cargo/Swift/Node/Python build caches, containers, ML models, and Xcode data — protecting dirty/unmerged worktrees and source code.",
            arguments: [
                PromptArgSpec(name: "extra_root", description: "Optional extra developer directory to audit.", required: false),
            ]
        ),
        PromptSpec(
            name: "ferro_duplicate_cleanup",
            description: "Two-phase SHA-256 duplicate hunt that keeps one verified copy per cluster and stages redundant copies through a Trash cleanup plan.",
            arguments: [
                PromptArgSpec(name: "path", description: "Directory path to scan (defaults to home directory).", required: false),
            ]
        ),
        PromptSpec(
            name: "ferro_system_health_audit",
            description: "Full macOS health check: Full Disk Access probe, Spotlight, APFS snapshots, FileVault, SSD SMART, swap pressure, apps, and startup items.",
            arguments: []
        ),
        PromptSpec(
            name: "ferro_unaccounted_space_detective",
            description: "Explain the gap between total used disk space and known caches by correlating dossier, top directories, large files, and dev footprints.",
            arguments: []
        ),
    ]

    static func promptsListJson() -> [[String: Any]] {
        allPrompts.map { prompt in
            [
                "name": prompt.name,
                "description": prompt.description,
                "arguments": prompt.arguments.map { arg in
                    [
                        "name": arg.name,
                        "description": arg.description,
                        "required": arg.required,
                    ]
                },
            ]
        }
    }

    static func promptGetResult(name: String, arguments: [String: String]) -> [String: Any]? {
        guard let spec = allPrompts.first(where: { $0.name == name }) else {
            return nil
        }

        let body: String
        switch name {
        case "ferro_low_disk_rescue":
            let target = arguments["target_free_gb"].map { "Target free space: \($0) GB.\n" } ?? ""
            body = """
            Run FerroDisk's Low-Disk Rescue procedure:
            \(target)1. Call `ferro_get_dossier` to check free/used space, unaccounted gap, and Full Disk Access status.
            2. Call `ferro_scan_cleanup_strata` to measure `dev_caches`, `system_caches`, `logs`, and `xcode_derived`.
            3. Call `ferro_scan_dev_footprints` to identify containers/VMs, ML caches, rebuildable build artifacts, and clean merged Git worktrees.
            4. Call `ferro_check_apfs_snapshots` and `ferro_search_large_files` (min_mb=250) to spot hidden space hogs.
            5. Call `ferro_plan_cleanup` with preset `safe_sweep` (or chosen paths) to generate a verified `plan_token`.
            6. Call `ferro_execute_cleanup` with `dry_run: true` first, present the exact paths/sizes and ask the user for explicit approval.
            7. Only after explicit approval, call `ferro_execute_cleanup` with `dry_run: false, confirm: true` (moves strictly to macOS Trash).
            """

        case "ferro_dev_environment_cleanup":
            let rootLine = arguments["extra_root"].map { "Extra root to inspect: `\($0)`.\n" } ?? ""
            body = """
            Run FerroDisk's Developer Environment Audit:
            \(rootLine)1. Call `ferro_scan_dev_footprints` (pass `extra_roots` if specified).
            2. Separate findings into: Safe Rebuildable, Clean Merged Worktrees, Caution (redownloadable models/VMs), and Protected (dirty/unmerged worktrees — NEVER delete).
            3. Summarize reclaimable GB and rebuild hints for each group.
            4. Call `ferro_plan_cleanup` with preset `build_artifacts`, `dev_caches`, or `stale_merged_worktrees`.
            5. Preview with `ferro_execute_cleanup(plan_token, dry_run=true)` and wait for explicit user confirmation before setting `dry_run=false, confirm=true`.
            """

        case "ferro_duplicate_cleanup":
            let path = arguments["path"] ?? "~"
            body = """
            Run FerroDisk's Exact Duplicate Cleanup procedure on `\(path)`:
            1. Call `ferro_find_duplicates` with `path: "\(path)"`, `min_kb: 200`, `limit: 25`.
            2. Verify each cluster is exact SHA-256 matched and decide which single copy to keep (newest, oldest, or shortest path).
            3. NEVER include the kept copy in cleanup. Pass only redundant copy paths to `ferro_plan_cleanup`.
            4. Preview with `ferro_execute_cleanup(plan_token, dry_run=true)` and confirm with the user before `dry_run=false, confirm=true`.
            """

        case "ferro_system_health_audit":
            body = """
            Run FerroDisk's macOS System Health Audit:
            1. Call `ferro_system_health` for Full Disk Access, Spotlight, APFS snapshots, FileVault, SSD SMART, swap pressure, and top processes.
            2. Call `ferro_scan_apps_and_startup` (`scope: "both"`) to spot large/unused apps and startup agents.
            3. Call `ferro_operation_history` to summarize recent verified cleanups.
            4. If Full Disk Access is limited, explain why protected caches/Mail/Safari/MobileSync are skipped and offer `ferro_maintenance_action(action="open_fda_settings")`.
            5. If DNS or swap issues appear, recommend safe remediation steps (`flush_dns`, closing top memory processes).
            """

        case "ferro_unaccounted_space_detective":
            body = """
            Investigate unaccounted disk usage with FerroDisk:
            1. Call `ferro_get_dossier` and compute `used_bytes - known_caches`.
            2. Call `ferro_drill_directory` on `~` and on the largest top-level subdirectories (`~/Library`, `~/Library/Containers`, `~/Library/Application Support`, `~/GitHub`).
            3. Call `ferro_scan_dev_footprints` and `ferro_search_large_files` (`min_mb: 500`).
            4. Present a ranked accounting table tying real paths/sizes to the used disk total and flag any TCC-protected directories skipped due to missing Full Disk Access.
            """

        default:
            body = spec.description
        }

        return [
            "description": spec.description,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        "type": "text",
                        "text": body,
                    ],
                ],
            ],
        ]
    }

    static func helpPayload(topic: String) -> [String: Any] {
        let normalized = topic.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseSafety: [String] = [
            "All deletions move items safely to macOS Trash via FileManager.trashItem — never permanent unlink.",
            "Protected roots (/, /System, /usr, /bin, /sbin, /var/db, /var/vm, /Applications, Home root, ~/Downloads root, ~/.Trash root, and symlinks resolving into them) are always blocked.",
            "Two-phase cleanup required: ferro_plan_cleanup -> ferro_execute_cleanup (defaults to dry_run=true; live Trash requires dry_run=false and confirm=true).",
            "Dirty, unmerged, and primary-branch Git worktrees are never auto-deleted.",
        ]

        switch normalized {
        case "low_disk_emergency", "low_disk":
            return [
                "topic": "low_disk_emergency",
                "title": "Low Disk Emergency Procedure",
                "steps": [
                    "1. ferro_get_dossier (check free bytes & Full Disk Access)",
                    "2. ferro_scan_cleanup_strata (measure dev_caches, system_caches, logs, xcode_derived)",
                    "3. ferro_scan_dev_footprints (find Docker/UTM VMs, ML caches, build outputs, merged worktrees)",
                    "4. ferro_check_apfs_snapshots & ferro_search_large_files(min_mb=250)",
                    "5. ferro_plan_cleanup(preset=\"safe_sweep\") -> review items & blocked list",
                    "6. ferro_execute_cleanup(plan_token, dry_run=true) -> confirm with user -> dry_run=false, confirm=true",
                ],
                "safety_invariants": baseSafety,
            ]

        case "dev_cleanup", "worktree_audit":
            return [
                "topic": normalized,
                "title": "Developer & Worktree Cleanup Procedure",
                "presets": [
                    "dev_caches": "Xcode DerivedData, CoreSimulator Caches, Cargo, Homebrew, npm, pnpm, uv, pip, Gradle.",
                    "build_artifacts": "Rebuildable target/, .build/, node_modules/, .next/, dist/, .venv/ directories.",
                    "stale_merged_worktrees": "Clean, merged, non-primary Git worktrees ONLY (verified via git --no-optional-locks).",
                    "xcode_derived": "Xcode DerivedData and Archives (Caution: verify archived dSYMs before removing Archives).",
                ] as [String: String],
                "steps": [
                    "1. ferro_scan_dev_footprints",
                    "2. Verify safety classification (never touch protected dirty/unmerged worktrees).",
                    "3. ferro_plan_cleanup(preset=...)",
                    "4. ferro_execute_cleanup(plan_token, dry_run=true) -> user confirmation -> dry_run=false, confirm=true",
                ],
                "safety_invariants": baseSafety,
            ]

        case "duplicate_hunt":
            return [
                "topic": "duplicate_hunt",
                "title": "Exact Duplicate Hunt Procedure",
                "steps": [
                    "1. ferro_find_duplicates(path=\"~\", min_kb=200, limit=25)",
                    "2. Confirm SHA-256 verification and select exactly one copy to keep per cluster.",
                    "3. Pass only redundant copy paths to ferro_plan_cleanup(paths=[...]).",
                    "4. Preview with dry_run=true and obtain confirmation before moving to Trash.",
                ],
                "safety_invariants": baseSafety,
            ]

        case "macos_permissions", "permissions":
            return [
                "topic": "macos_permissions",
                "title": "macOS Full Disk Access & Permissions",
                "steps": [
                    "1. ferro_maintenance_action(action=\"verify_permissions\") to test real TCC read access.",
                    "2. If limited, call ferro_maintenance_action(action=\"open_fda_settings\") to open System Settings -> Privacy & Security -> Full Disk Access.",
                    "3. Enable FerroDisk (and your terminal/harness app if running MCP via CLI).",
                    "4. Re-run scans so Mail, Safari, Messages, MobileSync, and protected Containers are counted accurately.",
                ],
                "safety_invariants": baseSafety,
            ]

        case "harness_setup", "harnesses":
            return [
                "topic": "harness_setup",
                "title": "Universal Harness MCP Registration",
                "cli_commands": [
                    "ferrodisk-mcp install    # Installs to ~/.local/bin/ferrodisk-mcp & registers across all detected harnesses",
                    "ferrodisk-mcp status     # Shows registration status across Claude, Codex, Antigravity, Gemini CLI, Cursor, Kiro, Copilot, OpenCode, Windsurf, Zed",
                    "ferrodisk-mcp uninstall  # Removes only the ferrodisk entry from all harness configs",
                ],
                "safety_invariants": baseSafety,
            ]

        default:
            return [
                "topic": "overview",
                "title": "FerroDisk MCP Server — Tools, Presets & Playbooks",
                "version": BuildIdentity.version,
                "tool_groups": [
                    "inspection": ["ferro_get_dossier", "ferro_drill_directory", "ferro_scan_dev_footprints", "ferro_search_large_files", "ferro_find_duplicates", "ferro_scan_cleanup_strata", "ferro_scan_apps_and_startup", "ferro_system_health", "ferro_check_apfs_snapshots", "ferro_operation_history", "ferro_help"],
                    "automated_cleanup": ["ferro_plan_cleanup", "ferro_execute_cleanup"],
                    "maintenance_and_memory": ["ferro_maintenance_action", "ferro_memory_manage"],
                ] as [String: [String]],
                "presets": ["dev_caches", "system_caches", "logs", "xcode_derived", "stale_merged_worktrees", "build_artifacts", "safe_sweep"],
                "playbooks": allPrompts.map(\.name),
                "help_topics": ["overview", "low_disk_emergency", "dev_cleanup", "worktree_audit", "duplicate_hunt", "macos_permissions", "harness_setup"],
                "safety_invariants": baseSafety,
            ]
        }
    }
}
