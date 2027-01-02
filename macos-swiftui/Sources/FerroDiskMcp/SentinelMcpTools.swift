import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
import FerroDiskSentinel
import Foundation

// MARK: - 7 Sentinel MCP Tools (ferro_sentinel_*)

struct SentinelMcpArgs: Sendable {
    let action: String
    let profileId: String?
    let proposalId: String?
    let toml: String?
    let prompt: String?
    let baseProfileId: String?
    let enabled: Bool?
    let mode: String?
    let confirm: Bool
    let markKeep: Bool
    let includeDisabled: Bool
    let maxSeconds: Double
    let playbookId: String
    let goal: String?
    let questionId: String?
    let answer: SentinelPlaybookAnswer?
    let path: String?
    let decision: String?
    let provider: String?
    let model: String?
    let minimumGigabytes: Double
    let limit: Int
    let recipeIds: Set<String>
    let treatment: String?
    let limitGigabytes: Int64
    let note: String?

    init(from dict: [String: Any]) {
        self.action = (dict["action"] as? String) ?? ""
        self.profileId = dict["profile_id"] as? String
        self.proposalId = dict["proposal_id"] as? String
        self.toml = dict["toml"] as? String
        self.prompt = dict["prompt"] as? String
        self.baseProfileId = dict["base_profile_id"] as? String
        self.enabled = dict["enabled"] as? Bool
        self.mode = dict["mode"] as? String
        self.confirm = (dict["confirm"] as? Bool) ?? false
        self.markKeep = (dict["mark_keep"] as? Bool) ?? false
        self.includeDisabled = (dict["include_disabled"] as? Bool) ?? false
        self.maxSeconds = max(0.5, min(30.0, (dict["max_seconds"] as? NSNumber)?.doubleValue ?? 4.0))
        self.playbookId = (dict["playbook_id"] as? String) ?? SentinelPlaybook.worktrees.id
        self.goal = dict["goal"] as? String
        self.questionId = dict["question_id"] as? String
        self.path = dict["path"] as? String
        self.decision = dict["decision"] as? String
        self.provider = dict["provider"] as? String
        self.model = dict["model"] as? String
        self.minimumGigabytes = max(1, min(1_000, (dict["min_gb"] as? NSNumber)?.doubleValue ?? 5))
        self.recipeIds = Set((dict["recipe_ids"] as? [String]) ?? [])
        self.treatment = dict["treatment"] as? String
        self.limitGigabytes = (dict["limit_gb"] as? NSNumber)?.int64Value ?? 10
        self.note = dict["note"] as? String
        self.limit = max(1, min(12, (dict["limit"] as? NSNumber)?.intValue ?? 8))
        self.answer = dict["answer"]
            .flatMap { try? JSONSerialization.data(withJSONObject: [$0]) }
            .flatMap { try? JSONDecoder().decode([SentinelPlaybookAnswer].self, from: $0).first }
    }
}

enum SentinelMcpTools {
    static let toolNames: Set<String> = [
        "ferro_sentinel_status",
        "ferro_sentinel_profiles",
        "ferro_sentinel_simulate",
        "ferro_sentinel_generate_profile",
        "ferro_sentinel_proposals",
        "ferro_sentinel_service",
        "ferro_sentinel_playbooks",
        "ferro_sentinel_recipes",
        "ferro_sentinel_investigate",
    ]

    static func toolDefinitions() -> [[String: Any]] {
        let readOnlyHints: [String: Any] = [
            "readOnlyHint": true,
            "destructiveHint": false,
            "idempotentHint": true,
            "openWorldHint": false,
        ]
        let guardedMutationHints: [String: Any] = [
            "readOnlyHint": false,
            "destructiveHint": false,
            "idempotentHint": false,
            "openWorldHint": false,
        ]

        return [
            [
                "name": "ferro_sentinel_status",
                "description": "Read-only Sentinel Disk Protector status: daemon state, SMAppService registration, headroom, active velocity anomalies, profile counts, and pending proposal count.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any](),
                    "additionalProperties": false,
                ],
                "annotations": readOnlyHints,
            ],
            [
                "name": "ferro_sentinel_profiles",
                "description": "Manage validated 1-to-many Sentinel TOML job profiles (list, get, create, update, toggle, delete). Rejects arbitrary shell strings and protected OS paths fail-closed.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["list", "get", "create", "update", "toggle", "delete"],
                            "description": "Profile management action (default: list).",
                        ],
                        "profile_id": ["type": "string", "description": "Target profile ID for get, toggle, or delete."],
                        "toml": ["type": "string", "description": "Validated schema_version=1 TOML text for create or update."],
                        "enabled": ["type": "boolean", "description": "Optional explicit enabled state for toggle."],
                        "mode": [
                            "type": "string",
                            "enum": ["inherit", "observe_only", "auto_trash", "guarded_reclaim"],
                            "description": "Optional operating mode override for toggle/update.",
                        ],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": guardedMutationHints,
            ],
            [
                "name": "ferro_sentinel_simulate",
                "description": "Read-only dry-run simulation of one Sentinel profile or all enabled profiles through all 9 fail-closed safety gates. Never mutates files.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "profile_id": ["type": "string", "description": "Optional single profile ID to simulate (simulates even if currently disabled)."],
                        "include_disabled": ["type": "boolean", "description": "When true, simulate disabled profiles as well."],
                        "max_seconds": ["type": "number", "description": "Soft scan deadline in seconds (default 4.0)."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": readOnlyHints,
            ],
            [
                "name": "ferro_sentinel_generate_profile",
                "description": "Read-only Generative UI profile builder: generates a validated SentinelJobProfile + typed config_ui controls + canonical TOML from natural language. Draft-only — never writes or enables files.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "prompt": ["type": "string", "description": "Plain-English description of what Sentinel should watch and guard."],
                        "base_profile_id": ["type": "string", "description": "Optional existing profile ID to iteratively refine."],
                    ],
                    "required": ["prompt"],
                    "additionalProperties": false,
                ],
                "annotations": readOnlyHints,
            ],
            [
                "name": "ferro_sentinel_proposals",
                "description": "Inspect, scan for, approve, or dismiss approval-gated self-learning Sentinel proposals in sentinel-proposals.json. Approving requires confirm=true.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["list", "inspect", "scan", "approve", "dismiss"],
                            "description": "Proposal operation (default: list).",
                        ],
                        "proposal_id": ["type": "string", "description": "Proposal ID for inspect, approve, or dismiss."],
                        "confirm": ["type": "boolean", "description": "Must be explicitly true for action=approve before any profile TOML is written."],
                        "mark_keep": ["type": "boolean", "description": "When true with action=dismiss, also records .keep in MachineMemoryStore."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": guardedMutationHints,
            ],
            [
                "name": "ferro_sentinel_service",
                "description": "Inspect or toggle the SMAppService.agent background Sentinel service (status, enable, disable). Enabling or disabling requires confirm=true.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["status", "enable", "disable"],
                            "description": "Service lifecycle operation (default: status).",
                        ],
                        "confirm": ["type": "boolean", "description": "Must be explicitly true for action=enable or action=disable."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": guardedMutationHints,
            ],
            [
                "name": "ferro_sentinel_playbooks",
                "description": "Sentinel playbooks sort items such as Git worktrees into groups, each with its own treatment. Report-only: nothing is removed. Actions: list, report, answer (saves one setting), draft (the AI model the user chose writes a playbook for your goal, tests it on real data and saves it for review, in up to three minutes), accept or discard (a draft), start_trial or stop_trial (follow what happens to suggested folders for two weeks), decide (record the user's own decision about one suggested folder; never decide for them).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["list", "report", "answer", "draft", "accept", "discard", "start_trial", "stop_trial", "decide"],
                                   "description": "Operation (default: list)."],
                        "playbook_id": ["type": "string", "description": "Playbook or draft to use (default: worktrees)."],
                        "goal": ["type": "string", "description": "What the playbook should do. Needed for action=draft."],
                        "question_id": ["type": "string", "description": "Question to answer. Needed for action=answer."],
                        "answer": ["description": "A number, true or false, or a list of text, to suit the question."],
                        "path": ["type": "string", "description": "Suggested folder. Needed for action=decide."],
                        "decision": ["type": "string", "enum": ["agree", "keep", "undo"],
                                     "description": "What the user decided. Needed for action=decide."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": guardedMutationHints,
            ],
            [
                "name": "ferro_sentinel_recipes",
                "description": "Check this Mac against Sentinel's recipes: known things that fill a disk, such as package caches, build data, AI models, virtual machines and backups. Actions: report (default, changes nothing), allow (lets recipes clean the folders they name now by themselves, which deletes files for good), stop (ends that), remember (saves the user's decision about a folder as a recipe; clean also lets it clean by itself). Use allow and remember only after the user decided, recipe by recipe. Never decide for them.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["report", "allow", "stop", "remember"],
                                   "description": "Operation (default: report)."],
                        "recipe_ids": ["type": "array", "items": ["type": "string"],
                                       "description": "Recipes the user named. Needed for allow and stop."],
                        "path": ["type": "string", "description": "Folder the user decided about. Needed for action=remember."],
                        "treatment": ["type": "string", "enum": SentinelRecipeTreatment.allCases.map(\.rawValue),
                                      "description": "For action=remember: clean (only for a proven cache), ask, or keep."],
                        "limit_gb": ["type": "integer", "description": "For action=remember: size limit in gigabytes (default: 10)."],
                        "note": ["type": "string", "description": "For action=remember: what the user loses, in one sentence."],
                        "confirm": ["type": "boolean", "description": "For allow and remember: true only if the user decided this."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": [
                    "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false,
                ],
            ],
            [
                "name": "ferro_sentinel_investigate",
                "description": "Find large folders that no recipe covers, and ask an AI model what they are. Sentinel checks each answer against measured facts. Report-only: nothing is removed. The user must choose the model first. Actions: models (list the options), choose (save the user's choice), run (can take up to three minutes). Ask the user which model to use and tell them what each option sends. Never choose for them.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["models", "choose", "run"],
                                   "description": "Operation (default: models)."],
                        "provider": ["type": "string", "enum": SentinelModelProvider.allCases.map(\.rawValue),
                                     "description": "Provider of the chosen model. Needed for action=choose."],
                        "model": ["type": "string", "description": "Name of the chosen model. Needed for action=choose."],
                        "confirm": ["type": "boolean", "description": "For action=choose: true only if the user picked this model."],
                        "min_gb": ["type": "number", "description": "Smallest folder to look into, in gigabytes (default: 5)."],
                        "limit": ["type": "integer", "description": "Most folders to look into, from 1 to 12 (default: 8)."],
                    ],
                    "additionalProperties": false,
                ],
                "annotations": [
                    "readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": true,
                ],
            ],
        ]
    }

    @MainActor
    static func handle(name: String, args: SentinelMcpArgs) async -> (payload: [String: Any], isError: Bool) {
        let home = resolvedSentinelHome()
        let store = SentinelProfileStore(homeDirectory: home)
        let appSupport = SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: home)
        let memoryStore = MachineMemoryStore(
            persistenceURL: appSupport.appendingPathComponent("machine_memory.json"),
            learnedRulesTomlURL: AppFolders.current.settings(home: home).appendingPathComponent("learned-rules.toml")
        )
        let learning = SentinelLearningEngine(
            profileStore: store,
            memoryStore: memoryStore,
            homeDirectory: home
        )
        let ipcClient = SentinelIpcClient(socketURL: SentinelIpcPaths.defaultSocketURL(homeDirectory: home))
        let observer = SentinelObserver(homeDirectory: home)

        switch name {
        case "ferro_sentinel_playbooks":
            return await handlePlaybooks(args: args, home: home, store: SentinelPlaybookStore(homeDirectory: home), observer: observer)

        case "ferro_sentinel_recipes":
            return await handleRecipes(args: args, home: home, config: store.loadConfig(), observer: observer)

        case "ferro_sentinel_investigate":
            return await handleInvestigation(args: args, home: home, observer: observer)

        case "ferro_sentinel_status":
            let config = store.loadConfig()
            let loaded = store.loadAll()
            let serviceStatus = SentinelServiceController(profileStore: store).status()
            let daemonStatus: SentinelDaemonStatus? = try? await ipcClient.call(method: "sentinel.status")
            let obsReport = await observer.observeLiveIndex()
            let pendingCount = await learning.pendingCount()
            let headroom = daemonStatus?.headroom ?? obsReport.headroom
            let anomalies = (daemonStatus?.recentAnomalies.isEmpty == false)
                ? (daemonStatus?.recentAnomalies ?? [])
                : obsReport.anomalies

            var result: [String: Any] = [
                "read_only": true,
                "is_enabled": config.isEnabled,
                "global_mode": config.globalMode.rawValue,
                "global_mode_label": config.globalMode.displayLabel,
                "service_status": serviceStatus.rawValue,
                "service_status_label": serviceStatus.displayLabel,
                "daemon_running": daemonStatus != nil,
                "profile_count": loaded.profiles.count,
                "enabled_profile_count": loaded.profiles.filter(\.enabled).count,
                "rejected_profile_count": loaded.rejectedFiles.count,
                "pending_proposal_count": pendingCount,
                "active_anomaly_count": anomalies.count,
                "anomalies": anomalies.map { a in
                    [
                        "id": a.id,
                        "path": a.path,
                        "label": a.label,
                        "severity": a.severity,
                        "delta_bytes": a.deltaBytes,
                        "delta_inodes": a.deltaInodes,
                        "summary": a.summary,
                    ]
                },
            ]
            if let d = daemonStatus {
                result["daemon"] = [
                    "pid": d.pid,
                    "rss_bytes": d.rssBytes,
                    "cpu_percent": d.cpuPercent,
                    "index_revision": d.indexRevision,
                    "uptime_seconds": d.uptimeSeconds,
                ]
            }
            if let h = headroom {
                result["headroom"] = [
                    "volume_name": h.volumeName,
                    "mount_point": h.mountPoint,
                    "total_bytes": h.totalBytes,
                    "available_bytes": h.availableBytes,
                    "free_percent": h.freePercent,
                    "tier": h.tier.rawValue,
                ]
            }
            return (result, false)

        case "ferro_sentinel_profiles":
            return await handleProfiles(args: args, store: store, ipcClient: ipcClient, home: home)

        case "ferro_sentinel_simulate":
            let config = store.loadConfig()
            let loaded = store.loadAll()
            let targetProfiles: [SentinelJobProfile]
            let includeDisabled: Bool
            if let pid = args.profileId, !pid.isEmpty {
                guard let hit = loaded.profiles.first(where: { $0.id == pid }) else {
                    return (["error": "Profile '\(pid)' not found."], true)
                }
                targetProfiles = [hit]
                includeDisabled = true
            } else {
                targetProfiles = loaded.profiles
                includeDisabled = args.includeDisabled
            }

            let simulator = SentinelDryRunSimulator(
                homeDirectory: home,
                memoryStore: memoryStore
            )
            let summary = await simulator.simulate(
                profiles: targetProfiles,
                globalMode: config.globalMode,
                includeDisabled: includeDisabled,
                maxScanSeconds: args.maxSeconds
            )
            let matchesJson: [[String: Any]] = summary.outcome.matched.prefix(80).map { m in
                [
                    "profile_id": m.profileId,
                    "profile_name": m.profileName,
                    "path": m.path,
                    "bytes": m.bytes,
                    "size_label": MangoByteFormat.format(m.bytes),
                    "file_count": m.fileCount,
                    "effective_mode": m.effectiveMode.rawValue,
                    "action_kind": m.actionKind.rawValue,
                    "outcome_label": m.outcomeLabel,
                ]
            }
            let blockedJson: [[String: Any]] = summary.outcome.deadLetters.prefix(80).map { dl in
                [
                    "profile_id": dl.profileId,
                    "path": dl.path,
                    "stage": dl.stage.rawValue,
                    "stage_number": dl.stage.stageNumber,
                    "reason": dl.reason,
                ]
            }
            return ([
                "read_only": true,
                "dry_run": true,
                "global_mode": summary.outcome.globalMode.rawValue,
                "duration_ms": summary.durationMs,
                "matched_count": summary.outcome.matched.count,
                "blocked_count": summary.outcome.deadLetters.count,
                "total_matched_bytes": summary.outcome.totalMatchedBytes,
                "total_matched_label": MangoByteFormat.format(summary.outcome.totalMatchedBytes),
                "total_matched_files": summary.outcome.totalMatchedFiles,
                "per_profile": summary.perProfile.map { row in
                    [
                        "profile_id": row.profileId,
                        "profile_name": row.profileName,
                        "match_count": row.matchCount,
                        "blocked_count": row.blockedCount,
                        "total_bytes": row.totalBytes,
                        "total_label": MangoByteFormat.format(row.totalBytes),
                    ]
                },
                "matches": matchesJson,
                "blocked": blockedJson,
            ], false)

        case "ferro_sentinel_generate_profile":
            guard let prompt = args.prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return (["error": "Missing required prompt."], true)
            }
            let baseProfile: SentinelJobProfile?
            if let baseId = args.baseProfileId, !baseId.isEmpty {
                baseProfile = store.loadAll().profiles.first { $0.id == baseId }
            } else {
                baseProfile = nil
            }
            let builder = SentinelGenUiProfileBuilder(homeDirectory: home, aiCompletionPort: nil)
            do {
                let draft = try await builder.generate(prompt: prompt, baseProfile: baseProfile)
                let toml = try SentinelTomlCodec.encode(draft.profile, homeDirectory: home)
                let configUiJson: [[String: Any]] = draft.profile.configUi.map { f in
                    var item: [String: Any] = [
                        "key_path": f.keyPath,
                        "label": f.label,
                        "control": f.control.rawValue,
                    ]
                    if let help = f.helpText { item["help_text"] = help }
                    if let opts = f.options { item["options"] = opts }
                    if let minV = f.minValue { item["min_value"] = minV }
                    if let maxV = f.maxValue { item["max_value"] = maxV }
                    return item
                }
                return ([
                    "read_only": true,
                    "draft_only": true,
                    "provider_used": draft.providerUsed,
                    "rationale": draft.rationale,
                    "changed_key_paths": draft.changedKeyPaths,
                    "warnings": draft.warnings,
                    "profile": serializeProfileSummary(draft.profile),
                    "config_ui": configUiJson,
                    "toml": toml,
                    "next_step": "Review the draft TOML and config_ui with the user; call ferro_sentinel_profiles(action='create', toml=...) only after explicit user confirmation.",
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        case "ferro_sentinel_proposals":
            return await handleProposals(args: args, learning: learning, observer: observer, ipcClient: ipcClient)

        case "ferro_sentinel_service":
            return await handleService(args: args, store: store, ipcClient: ipcClient)

        default:
            return (["error": "Unknown Sentinel tool: \(name)"], true)
        }
    }

    // MARK: - Sub-Handlers

    @MainActor
    private static func handleProfiles(
        args: SentinelMcpArgs,
        store: SentinelProfileStore,
        ipcClient: SentinelIpcClient,
        home: String
    ) async -> (payload: [String: Any], isError: Bool) {
        let action = args.action.isEmpty ? "list" : args.action
        switch action {
        case "list":
            let loaded = store.loadAll()
            return ([
                "read_only": true,
                "count": loaded.profiles.count,
                "profiles": loaded.profiles.map { serializeProfileSummary($0) },
                "rejected_files": loaded.rejectedFiles.map { rej in
                    [
                        "file_path": rej.filePath,
                        "origin": rej.origin.rawValue,
                        "reason": rej.reason,
                    ]
                },
            ], false)

        case "get":
            guard let pid = args.profileId, !pid.isEmpty else {
                return (["error": "profile_id is required for action=get."], true)
            }
            guard let profile = store.loadAll().profiles.first(where: { $0.id == pid }) else {
                return (["error": "Profile '\(pid)' not found."], true)
            }
            let toml = (try? SentinelTomlCodec.encode(profile, homeDirectory: home)) ?? ""
            var payload = serializeProfileSummary(profile)
            payload["toml"] = toml
            return (payload, false)

        case "create", "update":
            guard let rawToml = args.toml, !rawToml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return (["error": "toml is required for action=\(action)."], true)
            }
            do {
                var parsed = try SentinelTomlCodec.decode(rawToml, defaultOrigin: .user, homeDirectory: home)
                if let modeRaw = args.mode, let parsedMode = SentinelOperatingMode(rawValue: modeRaw) {
                    parsed.mode = parsedMode
                }
                if let enabled = args.enabled {
                    parsed.enabled = enabled
                }
                let savedURL = try store.saveUserProfile(parsed)
                let _: [String: String]? = try? await ipcClient.call(method: "sentinel.reload")
                return ([
                    "action": action,
                    "profile_id": parsed.id,
                    "file_path": savedURL.path,
                    "profile": serializeProfileSummary(parsed),
                ], false)
            } catch {
                return (["error": "Validation failed (fail-closed): \(error.localizedDescription)"], true)
            }

        case "toggle":
            guard let pid = args.profileId, !pid.isEmpty else {
                return (["error": "profile_id is required for action=toggle."], true)
            }
            guard var profile = store.loadAll().profiles.first(where: { $0.id == pid }) else {
                return (["error": "Profile '\(pid)' not found."], true)
            }
            profile.enabled = args.enabled ?? !profile.enabled
            if let modeRaw = args.mode, let parsedMode = SentinelOperatingMode(rawValue: modeRaw) {
                profile.mode = parsedMode
            }
            do {
                let savedURL = try store.saveUserProfile(profile)
                let _: [String: String]? = try? await ipcClient.call(method: "sentinel.reload")
                return ([
                    "action": "toggle",
                    "profile_id": profile.id,
                    "enabled": profile.enabled,
                    "mode": profile.mode.rawValue,
                    "file_path": savedURL.path,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        case "delete":
            guard let pid = args.profileId, !pid.isEmpty else {
                return (["error": "profile_id is required for action=delete."], true)
            }
            do {
                let removed = try store.deleteUserProfile(id: pid)
                let _: [String: String]? = try? await ipcClient.call(method: "sentinel.reload")
                return ([
                    "action": "delete",
                    "profile_id": pid,
                    "deleted": removed,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        default:
            return (["error": "Unknown profiles action: \(action)"], true)
        }
    }

    @MainActor
    private static func handleProposals(
        args: SentinelMcpArgs,
        learning: SentinelLearningEngine,
        observer: SentinelObserver,
        ipcClient: SentinelIpcClient
    ) async -> (payload: [String: Any], isError: Bool) {
        let action = args.action.isEmpty ? "list" : args.action
        let iso = ISO8601DateFormatter()

        switch action {
        case "list":
            let all = await learning.listProposals()
            let pending = all.filter { $0.state == .pendingApproval }
            return ([
                "read_only": true,
                "pending_count": pending.count,
                "total_count": all.count,
                "proposals": all.map { serializeProposal($0, iso: iso) },
            ], false)

        case "inspect":
            guard let id = args.proposalId, !id.isEmpty else {
                return (["error": "proposal_id is required for action=inspect."], true)
            }
            let all = await learning.listProposals()
            guard let hit = all.first(where: { $0.id == id }) else {
                return (["error": "Proposal '\(id)' not found."], true)
            }
            return (serializeProposal(hit, iso: iso), false)

        case "scan":
            let obsReport = await observer.observeLiveIndex()
            let newlyDrafted = await learning.detectAndDraftProposals(anomalies: obsReport.anomalies)
            return ([
                "action": "scan",
                "drafted_count": newlyDrafted.count,
                "pending_only": true,
                "proposals": newlyDrafted.map { serializeProposal($0, iso: iso) },
            ], false)

        case "approve":
            guard let id = args.proposalId, !id.isEmpty else {
                return (["error": "proposal_id is required for action=approve."], true)
            }
            guard args.confirm else {
                return ([
                    "error": "Explicit user approval required: pass confirm=true to write and enable the approved profile TOML.",
                ], true)
            }
            do {
                let approved = try await learning.approveProposal(id: id, enableImmediately: true)
                let _: [String: String]? = try? await ipcClient.call(method: "sentinel.reload")
                return ([
                    "action": "approve",
                    "proposal_id": id,
                    "profile_id": approved.id,
                    "mode": approved.mode.rawValue,
                    "enabled": approved.enabled,
                    "origin": approved.origin.rawValue,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        case "dismiss":
            guard let id = args.proposalId, !id.isEmpty else {
                return (["error": "proposal_id is required for action=dismiss."], true)
            }
            do {
                try await learning.dismissProposal(id: id, markKeepInMemory: args.markKeep)
                return ([
                    "action": "dismiss",
                    "proposal_id": id,
                    "marked_keep": args.markKeep,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        default:
            return (["error": "Unknown proposals action: \(action)"], true)
        }
    }

    @MainActor
    private static func handleService(
        args: SentinelMcpArgs,
        store: SentinelProfileStore,
        ipcClient: SentinelIpcClient
    ) async -> (payload: [String: Any], isError: Bool) {
        let action = args.action.isEmpty ? "status" : args.action
        let controller = SentinelServiceController(profileStore: store)

        switch action {
        case "status":
            let config = store.loadConfig()
            let svcStatus = controller.status()
            let reachable = await ipcClient.isDaemonReachable()
            return ([
                "read_only": true,
                "is_enabled": config.isEnabled,
                "global_mode": config.globalMode.rawValue,
                "service_status": svcStatus.rawValue,
                "service_status_label": svcStatus.displayLabel,
                "daemon_reachable": reachable,
            ], false)

        case "enable":
            guard args.confirm else {
                return ([
                    "error": "Explicit user confirmation required: pass confirm=true to register SMAppService.agent and enable Sentinel.",
                ], true)
            }
            do {
                let status = try controller.enable()
                let config = store.loadConfig()
                return ([
                    "action": "enable",
                    "is_enabled": config.isEnabled,
                    "global_mode": config.globalMode.rawValue,
                    "service_status": status.rawValue,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        case "disable":
            guard args.confirm else {
                return ([
                    "error": "Explicit user confirmation required: pass confirm=true to unregister SMAppService.agent and disable Sentinel.",
                ], true)
            }
            do {
                let status = try await controller.disable()
                let config = store.loadConfig()
                return ([
                    "action": "disable",
                    "is_enabled": config.isEnabled,
                    "service_status": status.rawValue,
                ], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }

        default:
            return (["error": "Unknown service action: \(action)"], true)
        }
    }

    // MARK: - Recipes

    @MainActor
    private static func handleRecipes(
        args: SentinelMcpArgs, home: String, config: SentinelConfig, observer: SentinelObserver
    ) async -> (payload: [String: Any], isError: Bool) {
        let store = SentinelRecipeStore(homeDirectory: home)
        let permissions = SentinelRecipePermissions(homeDirectory: home)
        var stillNeeded: [String] = []
        if !config.isEnabled { stillNeeded.append("Turn on the background guard.") }
        if config.globalMode != .guardedReclaim {
            stillNeeded.append("Set the guard to Guarded Reclaim, the only mode that may delete for good.")
        }
        func allowedReply(_ extra: [String: Any] = [:]) -> (payload: [String: Any], isError: Bool) {
            (extra.merging(["allowed": permissions.allowed().keys.sorted(), "still_needed": stillNeeded]) { $1 }, false)
        }
        let needsUser = "Ask the user to decide, then call again with confirm=true."
        do {
            switch args.action {
            case "", "report":
                return await reportRecipes(store.load(), permissions: permissions, stillNeeded: stillNeeded, observer: observer)
            case "allow":
                let cleanable = store.load().recipes.filter { $0.treatment == .clean }
                let named = cleanable.filter { args.recipeIds.contains($0.id) }
                guard !named.isEmpty, named.count == args.recipeIds.count else {
                    return (["error": "recipe_ids may only name recipes with treatment clean: \(cleanable.map(\.id).joined(separator: ", "))."], true)
                }
                guard args.confirm else {
                    return ([
                        "error": "Show the user what each recipe may delete for good. \(needsUser)",
                        "would_clean": named.map { ["id": $0.id, "folders": $0.paths, "note": $0.note] as [String: Any] },
                    ], true)
                }
                try permissions.allow(named)
                return allowedReply()
            case "stop":
                try permissions.stop(args.recipeIds)
                return allowedReply()
            case "remember":
                guard let path = args.path, let note = args.note,
                      let treatment = args.treatment.flatMap(SentinelRecipeTreatment.init) else {
                    return (["error": "action=remember needs path, treatment and note."], true)
                }
                guard args.confirm else { return (["error": needsUser], true) }
                let recipe = try store.remember(path, as: treatment, aboveGigabytes: args.limitGigabytes, note: note)
                if treatment == .clean { try permissions.allow([recipe]) } else { try permissions.stop([recipe.id]) }
                return allowedReply(["recipe_id": recipe.id])
            default:
                return (["error": "Unknown action '\(args.action)'. Use report, allow, stop or remember."], true)
            }
        } catch {
            return (["error": error.localizedDescription], true)
        }
    }

    @MainActor
    private static func reportRecipes(
        _ loaded: SentinelRecipeLoadResult, permissions: SentinelRecipePermissions, stillNeeded: [String],
        observer: SentinelObserver
    ) async -> (payload: [String: Any], isError: Bool) {
        let found = await observer.surveyRecipes(loaded.recipes)
        let allowed = permissions.allowed()
        let changed = permissions.needingNewAnswer(among: loaded.recipes)
        return ([
            "report_only": true,
            "recipe_count": loaded.recipes.count,
            "still_needed": stillNeeded,
            // Paused since an update, until the user allows them again.
            "needs_new_answer": changed.map { recipe in
                ["id": recipe.id, "new_folders": recipe.paths.filter { allowed[recipe.id]?.folders.contains($0) != true }] as [String: Any]
            },
            "found": found.map { finding in
                [
                    "id": finding.recipe.id, "name": finding.recipe.name, "area": finding.recipe.area.rawValue,
                    "treatment": finding.recipe.treatment.rawValue, "note": finding.recipe.note,
                    "state": finding.state.rawValue, "bytes": finding.bytes,
                    "size": FerroSystemDossier.formatBytes(finding.bytes),
                    "limit": FerroSystemDossier.formatBytes(finding.recipe.aboveSizeMB * 1_048_576),
                    "cleans_by_itself": finding.recipe.treatment == .clean && allowed[finding.recipe.id]?.covers(finding.recipe) == true,
                    "busy_with": finding.busyWith, "folders": json(finding.folders),
                ] as [String: Any]
            },
            "rejected_files": loaded.rejected.map { ["file": $0.filePath, "reason": $0.reason] },
        ], loaded.recipes.isEmpty)
    }

    // MARK: - Investigator

    @MainActor
    private static func handleInvestigation(
        args: SentinelMcpArgs, home: String, observer: SentinelObserver
    ) async -> (payload: [String: Any], isError: Bool) {
        let store = SentinelModelChoiceStore(homeDirectory: home)
        do {
            switch args.action {
            case "", "models":
                return ([
                    "chosen": (try? store.load()).map(json) ?? NSNull(),
                    "options": json(await SentinelModelOption.available()),
                ], false)
            case "choose":
                guard let provider = args.provider.flatMap(SentinelModelProvider.init), let model = args.model else {
                    return (["error": "action=choose needs provider and model."], true)
                }
                let choice = try SentinelModelChoice(provider: provider, model: model)
                guard args.confirm else {
                    return (["error": "Ask the user to pick this model, then call again with confirm=true."], true)
                }
                try store.save(choice)
                return (["chosen": json(choice)], false)
            case "run":
                return try await runInvestigation(args: args, choice: store.load(), home: home, observer: observer)
            default:
                return (["error": "Unknown action '\(args.action)'. Use models, choose or run."], true)
            }
        } catch SentinelModelChoiceError.notChosen {
            return await modelChoiceNeeded()
        } catch {
            return (["error": error.localizedDescription], true)
        }
    }

    @MainActor
    private static func modelChoiceNeeded() async -> (payload: [String: Any], isError: Bool) {
        ([
            "needs_model_choice": true,
            "error": "The user has not chosen a model yet. Show them the options and what each one sends, then call ferro_sentinel_investigate with action=choose.",
            "options": json(await SentinelModelOption.available()),
        ], true)
    }

    @MainActor
    private static func runInvestigation(
        args: SentinelMcpArgs, choice: SentinelModelChoice, home: String, observer: SentinelObserver
    ) async throws -> (payload: [String: Any], isError: Bool) {
        let recipes = SentinelRecipeStore(homeDirectory: home).load().recipes
        guard let folders = await observer.unknownFolders(
            besides: recipes, minimumBytes: Int64(args.minimumGigabytes * 1e9), limit: args.limit) else {
            return (["error": "There is no saved disk index yet. Open FerroDisk and let it finish a scan first."], true)
        }
        let findings = try await SentinelInvestigator(model: choice.connect(), homeDirectory: home).investigate(folders)
        return ([
            "report_only": true,
            "model": json(choice),
            "findings": findings.map { finding in
                [
                    "path": finding.folder.path, "size": FerroSystemDossier.formatBytes(finding.folder.bytes),
                    "bytes": finding.folder.bytes, "idle_days": finding.folder.idleDays.map { $0 as Any } ?? NSNull(),
                    "evidence": finding.folder.evidence.map(\.rawValue).sorted(),
                    "used_by": finding.folder.usedBy ?? NSNull() as Any,
                    "what": finding.what, "loses": finding.loses, "suggestion": finding.treatment.rawValue,
                    "changed_because": finding.changedBecause ?? NSNull() as Any,
                ] as [String: Any]
            },
        ], false)
    }

    // MARK: - Playbooks

    @MainActor
    private static func handlePlaybooks(
        args: SentinelMcpArgs, home: String, store: SentinelPlaybookStore, observer: SentinelObserver
    ) async -> (payload: [String: Any], isError: Bool) {
        let loaded = store.load()
        if args.action.isEmpty || args.action == "list" {
            return ([
                "playbooks": loaded.playbooks.map { playbook in
                    [
                        "id": playbook.id, "name": playbook.name, "summary": playbook.summary, "roots": playbook.roots,
                        "questions": json(playbook.questions), "answers": json(store.answers(for: playbook)),
                        "trial": trialSummary(playbook, store: store),
                    ] as [String: Any]
                },
                "drafts": json(store.drafts()),
                "rejected_files": loaded.rejected,
            ], false)
        }
        if ["draft", "accept", "discard"].contains(args.action) {
            return await handlePlaybookDraft(args: args, home: home, store: store, observer: observer)
        }
        let candidates = loaded.playbooks + store.drafts().map(\.playbook)
        guard let playbook = candidates.first(where: { $0.id == args.playbookId }) else {
            return (["error": "There is no playbook '\(args.playbookId)'."], true)
        }
        switch args.action {
        case "report":
            let items = await observer.playbookItems(for: playbook)
            let answers = store.answers(for: playbook)
            if store.trial(id: playbook.id)?.isRunning == true {
                _ = try? store.updateTrial(id: playbook.id) { $0.note(items, by: playbook, answers: answers) }
            }
            let report = playbook.report(
                on: items, answers: answers, keeping: store.trial(id: playbook.id)?.keptPaths ?? [])
            return ([
                "playbook_id": playbook.id,
                "report_only": true,
                "item_count": items.count,
                "trial": trialSummary(playbook, store: store),
                "groups": serializeGroups(report),
            ], false)
        case "answer":
            guard let questionId = args.questionId, let answer = args.answer else {
                return (["error": "action=answer needs question_id and answer."], true)
            }
            do {
                try store.save(answer, to: questionId, in: playbook)
                return (["saved": true, "answers": json(store.answers(for: playbook))], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }
        case "start_trial", "stop_trial", "decide":
            do {
                switch args.action {
                case "start_trial": try store.startTrial(id: playbook.id)
                case "stop_trial": try store.stopTrial(id: playbook.id)
                default: try recordDecision(args: args, playbook: playbook, store: store)
                }
                return (["playbook_id": playbook.id, "report_only": true,
                         "trial": trialSummary(playbook, store: store)], false)
            } catch {
                return (["error": error.localizedDescription], true)
            }
        default:
            return (["error": "Unknown action '\(args.action)'. Use list, report, answer, draft, accept, discard, start_trial, stop_trial or decide."], true)
        }
    }

    private static func recordDecision(
        args: SentinelMcpArgs, playbook: SentinelPlaybook, store: SentinelPlaybookStore
    ) throws {
        guard let path = args.path, let decision = args.decision, ["agree", "keep", "undo"].contains(decision) else {
            throw SentinelPlaybookError.invalid("a decision needs a path, and agree, keep or undo.")
        }
        guard let known = store.trial(id: playbook.id)?.suggestions.last(where: { $0.item.path == path }) else {
            throw SentinelPlaybookError.invalid("that folder was not suggested in a trial.")
        }
        try store.updateTrial(id: playbook.id) {
            if decision == "undo" { $0.undoDecision(path: path) }
            else { $0.decide(known.item, treatment: known.treatment, agreed: decision == "agree") }
        }
    }

    private static func trialSummary(_ playbook: SentinelPlaybook, store: SentinelPlaybookStore) -> Any {
        guard let trial = store.trial(id: playbook.id) else { return NSNull() }
        let answers = store.answers(for: playbook)
        let result = trial.result(for: playbook, answers: answers)
        var daysLeft = 0
        let state: String
        switch result.state {
        case .running(let days): (state, daysLeft) = ("running", days)
        case .needsMore: state = "needs_more_suggestions"
        case .needsChange: state = "needs_a_changed_answer"
        case .passed: state = "passed"
        }
        return [
            "running": trial.isRunning, "state": state, "days_left": daysLeft,
            "right": result.good, "wrong": result.bad, "undecided": result.undecided,
            "suggested_answer": trial.lesson(for: playbook, answers: answers).map { json($0) } ?? NSNull(),
        ] as [String: Any]
    }

    @MainActor
    private static func handlePlaybookDraft(
        args: SentinelMcpArgs, home: String, store: SentinelPlaybookStore, observer: SentinelObserver
    ) async -> (payload: [String: Any], isError: Bool) {
        do {
            switch args.action {
            case "accept":
                try store.acceptDraft(id: args.playbookId)
                return (["accepted": args.playbookId, "report_only": true], false)
            case "discard":
                try store.discardDraft(id: args.playbookId)
                return (["discarded": args.playbookId], false)
            default:
                guard let goal = args.goal else { return (["error": "action=draft needs a goal."], true) }
                let base = SentinelPlaybook.worktrees
                let model = try await SentinelModelChoiceStore(homeDirectory: home).load().connect()
                let items = await observer.playbookItems(for: base)
                let draft = try await SentinelPlaybookComposer(model: model)
                    .compose(goal: goal, id: store.newDraftId(), roots: base.roots, items: items,
                             decisions: store.decisions(roots: base.roots))
                try store.save(draft)
                return ([
                    "draft_id": draft.playbook.id, "name": draft.playbook.name, "summary": draft.playbook.summary,
                    "model": draft.model, "rounds": draft.rounds, "concerns": draft.concerns,
                    "questions": json(draft.playbook.questions), "report_only": true,
                    "groups": serializeGroups(draft.playbook.report(on: items)),
                ], false)
            }
        } catch SentinelModelChoiceError.notChosen {
            return await modelChoiceNeeded()
        } catch {
            return (["error": error.localizedDescription], true)
        }
    }

    private static func serializeGroups(_ report: SentinelPlaybookReport) -> [[String: Any]] {
        report.groups.map { group in
            [
                "id": group.id, "title": group.title, "reason": group.reason,
                "treatment": group.treatment.rawValue, "treatment_label": group.treatment.displayLabel,
                "count": group.items.count, "known_bytes": group.knownBytes,
                "size": FerroSystemDossier.formatBytes(group.knownBytes),
                "unsized_count": group.items.filter { $0.bytes == nil }.count,
                // Largest first. The count above is always complete.
                "largest_items": json(Array(group.items.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }.prefix(10))),
            ]
        }
    }

    private static func json<Value: Encodable>(_ value: Value) -> Any {
        (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
    }

    // MARK: - Serialization & Env Helpers

    private static func resolvedSentinelHome() -> String {
        if let override = ProcessInfo.processInfo.environment["FERRODISK_SENTINEL_HOME"],
           !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return override
        }
        return NSHomeDirectory()
    }

    private static func serializeProfileSummary(_ p: SentinelJobProfile) -> [String: Any] {
        [
            "schema_version": p.schemaVersion,
            "id": p.id,
            "name": p.name,
            "description": p.description ?? "",
            "category": p.category.rawValue,
            "enabled": p.enabled,
            "priority": p.priority,
            "mode": p.mode.rawValue,
            "origin": p.origin.rawValue,
            "action_kind": p.action.kind.rawValue,
            "action_adapter": p.action.adapter?.rawValue ?? "",
            "trigger_count": p.triggers.count,
            "primary_path_glob": p.triggers.first?.pathGlob ?? "",
            "min_age_hours": p.guards.minAgeHours,
            "max_bytes_per_run": p.budget.maxBytesPerRun,
            "config_ui_count": p.configUi.count,
        ]
    }

    private static func serializeProposal(_ p: SentinelLearnedProposal, iso: ISO8601DateFormatter) -> [String: Any] {
        [
            "id": p.id,
            "state": p.state.rawValue,
            "pattern_signature": p.patternSignature,
            "evidence_kind": p.evidence.kind.rawValue,
            "evidence_summary": p.evidence.summary,
            "observed_count": p.evidence.observedCount,
            "preview_match_count": p.previewMatchCount,
            "preview_bytes": p.previewBytes,
            "preview_bytes_label": MangoByteFormat.format(p.previewBytes),
            "preview_blocked_count": p.previewBlockedCount,
            "draft_profile_id": p.draftProfile.id,
            "draft_profile_name": p.draftProfile.name,
            "draft_profile_mode": p.draftProfile.mode.rawValue,
            "created_at": iso.string(from: p.createdAt),
            "updated_at": iso.string(from: p.updatedAt),
        ]
    }
}
