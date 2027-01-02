import Foundation
import XCTest

final class FerroDiskMcpServerTests: XCTestCase {
    private static let expectedTools: Set<String> = [
        "ferro_get_dossier",
        "ferro_drill_directory",
        "ferro_scan_dev_footprints",
        "ferro_search_large_files",
        "ferro_find_duplicates",
        "ferro_scan_cleanup_strata",
        "ferro_scan_apps_and_startup",
        "ferro_system_health",
        "ferro_check_apfs_snapshots",
        "ferro_operation_history",
        "ferro_help",
        "ferro_plan_cleanup",
        "ferro_execute_cleanup",
        "ferro_maintenance_action",
        "ferro_memory_manage",
        "ferro_sentinel_status",
        "ferro_sentinel_playbooks",
        "ferro_sentinel_recipes",
        "ferro_sentinel_investigate",
        "ferro_sentinel_profiles",
        "ferro_sentinel_simulate",
        "ferro_sentinel_generate_profile",
        "ferro_sentinel_proposals",
        "ferro_sentinel_service",
        "ferro_index_service",
    ]

    private static let expectedPrompts: Set<String> = [
        "ferro_low_disk_rescue",
        "ferro_dev_environment_cleanup",
        "ferro_duplicate_cleanup",
        "ferro_system_health_audit",
        "ferro_unaccounted_space_detective",
    ]

    func testDisconnectedReaderEndsServerCleanly() throws {
        let server = Process()
        server.executableURL = try locateMcpBinary()
        let input = Pipe()
        let output = Pipe()
        server.standardInput = input
        server.standardOutput = output
        server.standardError = FileHandle.nullDevice
        try server.run()
        try output.fileHandleForReading.close()
        try input.fileHandleForWriting.write(contentsOf: Data("{\"id\":1,\"method\":\"ping\"}\n".utf8))
        try input.fileHandleForWriting.close()
        server.waitUntilExit()
        XCTAssertEqual(server.terminationReason, .exit)
        XCTAssertEqual(server.terminationStatus, 0)
    }

    private func locateMcpBinary() throws -> URL {
        let testFile = URL(fileURLWithPath: #filePath)
        let pkgRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fm = FileManager.default
        let candidates = [
            pkgRoot.appendingPathComponent(".build/debug/ferrodisk-mcp"),
            pkgRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/ferrodisk-mcp"),
            pkgRoot.appendingPathComponent(".build/out/Products/Debug/ferrodisk-mcp"),
            pkgRoot.appendingPathComponent(".build/release/ferrodisk-mcp"),
        ]
        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url
        }
        throw XCTSkip("ferrodisk-mcp binary not found — build with `swift build` before running MCP integration tests.")
    }

    private func writeMessage(_ object: [String: Any], to handle: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [])
        data.append(0x0A)
        try handle.write(contentsOf: data)
    }

    private func runSession(
        binary: URL,
        messages: [[String: Any]],
        extraEnv: [String: String] = [:]
    ) throws -> [Int: [String: Any]] {
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = binary
        if !extraEnv.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnv { env[k] = v }
            proc.environment = env
        }
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        let input = try messages.reduce(into: Data()) { data, message in
            data.append(try JSONSerialization.data(withJSONObject: message))
            data.append(0x0A)
        }
        try proc.run()

        // Drain replies concurrently. Either pipe can fill during the tools/list exchange.
        let writer = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: writer) {
            let handle = inPipe.fileHandleForWriting
            defer { try? handle.close() }
            do { try handle.write(contentsOf: input) }
            catch { XCTFail("Cannot send MCP requests: \(error)") }
        }
        let stdoutData = outPipe.fileHandleForReading.readDataToEndOfFile()
        writer.wait()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0, "ferrodisk-mcp should exit 0 cleanly on EOF")

        let lines = String(decoding: stdoutData, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
        var byId: [Int: [String: Any]] = [:]
        for line in lines {
            if let data = line.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let id = obj["id"] as? Int {
                byId[id] = obj
            }
        }
        return byId
    }

    func testInitializeList15Tools5PlaybooksDuplicatesAndHelp() throws {
        let binary = try locateMcpBinary()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_test_\(UUID().uuidString)", isDirectory: true)
        let rustProj = tempDir.appendingPathComponent("demo-rust", isDirectory: true)
        try FileManager.default.createDirectory(at: rustProj.appendingPathComponent("target/debug"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("name = \"demo\"\n".utf8).write(to: rustProj.appendingPathComponent("Cargo.toml"))
        let dupContent = Data(repeating: 0x55, count: 4096)
        try dupContent.write(to: tempDir.appendingPathComponent("dup-a.bin"))
        try dupContent.write(to: tempDir.appendingPathComponent("dup-b.bin"))
        try Data(repeating: 0x33, count: 120_000).write(to: rustProj.appendingPathComponent("target/debug/bin"))

        let byId = try runSession(binary: binary, messages: [
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05", "capabilities": [String: Any](), "clientInfo": ["name": "Tests", "version": "0.4.0"]]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "id": 2, "method": "ping"],
            ["jsonrpc": "2.0", "id": 3, "method": "tools/list"],
            ["jsonrpc": "2.0", "id": 4, "method": "prompts/list"],
            ["jsonrpc": "2.0", "id": 5, "method": "prompts/get", "params": ["name": "ferro_low_disk_rescue", "arguments": ["target_free_gb": "40"]]],
            ["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "ferro_help", "arguments": ["topic": "overview"]]],
            ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "ferro_find_duplicates", "arguments": ["path": tempDir.path, "min_kb": 1, "limit": 10]]],
            ["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "ferro_system_health", "arguments": [String: Any]()]],
            ["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "ferro_operation_history", "arguments": ["limit": 5]]],
        ])

        let initRes = byId[1]?["result"] as? [String: Any]
        XCTAssertEqual(initRes?["protocolVersion"] as? String, "2024-11-05")
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let product = try String(contentsOf: repository.appendingPathComponent("VERSION"), encoding: .utf8)
        XCTAssertEqual((initRes?["serverInfo"] as? [String: Any])?["version"] as? String, product.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertNotNil(byId[2]?["result"])

        let tools = (byId[3]?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        XCTAssertEqual(tools.count, Self.expectedTools.count)
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), Self.expectedTools)
        let execTool = tools.first { ($0["name"] as? String) == "ferro_execute_cleanup" }
        XCTAssertEqual((execTool?["annotations"] as? [String: Any])?["destructiveHint"] as? Bool, true)
        let planTool = tools.first { ($0["name"] as? String) == "ferro_plan_cleanup" }
        XCTAssertEqual((planTool?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, true)

        let prompts = (byId[4]?["result"] as? [String: Any])?["prompts"] as? [[String: Any]] ?? []
        XCTAssertEqual(Set(prompts.compactMap { $0["name"] as? String }), Self.expectedPrompts)

        let promptGetText = (((byId[5]?["result"] as? [String: Any])?["messages"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["text"] as? String ?? ""
        XCTAssertTrue(promptGetText.contains("40 GB"))
        XCTAssertTrue(promptGetText.contains("ferro_plan_cleanup"))

        let helpText = (((byId[6]?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        XCTAssertTrue(helpText.contains("low_disk_emergency"))

        let dupText = (((byId[7]?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        XCTAssertTrue(dupText.contains("dup-a.bin"))
        XCTAssertTrue(dupText.contains("dup-b.bin"))
        XCTAssertTrue(dupText.contains("\"cluster_count\":1"))

        let healthRes = byId[8]?["result"] as? [String: Any]
        XCTAssertEqual(healthRes?["isError"] as? Bool, false)
        let histRes = byId[9]?["result"] as? [String: Any]
        XCTAssertEqual(histRes?["isError"] as? Bool, false)
    }

    func testTwoPhasePlanAndExecuteViaMcpProtocol() throws {
        let binary = try locateMcpBinary()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_cleanup_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let disposable = tempDir.appendingPathComponent("disposable.cache")
        try Data(repeating: 0xAA, count: 4096).write(to: disposable)

        // Step 1: Plan cleanup (returns token, blocks /System/Library).
        let planReplies = try runSession(binary: binary, messages: [
            ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ferro_plan_cleanup", "arguments": ["paths": [disposable.path, "/System/Library"]]]],
        ])
        let planText = (((planReplies[1]?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        let planObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(planText.utf8)) as? [String: Any])
        XCTAssertEqual(planObj["eligible_count"] as? Int, 1)
        XCTAssertEqual(planObj["blocked_count"] as? Int, 1)
        let token = try XCTUnwrap(planObj["plan_token"] as? String)
        XCTAssertFalse(token.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: disposable.path))

        // Note: tokens live in-process; test full same-session sequence next!
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = binary
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()

        let inH = inPipe.fileHandleForWriting
        let outH = outPipe.fileHandleForReading

        func sendAndRead(_ msg: [String: Any]) throws -> [String: Any] {
            try writeMessage(msg, to: inH)
            var buf = Data()
            while true {
                let ch = outH.readData(ofLength: 1)
                if ch.isEmpty { break }
                if ch[0] == 0x0A { break }
                buf.append(ch)
            }
            return try XCTUnwrap(JSONSerialization.jsonObject(with: buf) as? [String: Any])
        }

        let pResp = try sendAndRead(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ferro_plan_cleanup", "arguments": ["paths": [disposable.path]]]])
        let pText = (((pResp["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        let pObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(pText.utf8)) as? [String: Any])
        let liveToken = try XCTUnwrap(pObj["plan_token"] as? String)

        // Dry run keeps file on disk.
        let dryResp = try sendAndRead(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "ferro_execute_cleanup", "arguments": ["plan_token": liveToken, "dry_run": true]]])
        XCTAssertEqual((dryResp["result"] as? [String: Any])?["isError"] as? Bool, false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: disposable.path))

        // Unconfirmed live execution is rejected.
        let rejResp = try sendAndRead(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "ferro_execute_cleanup", "arguments": ["plan_token": liveToken, "dry_run": false, "confirm": false]]])
        XCTAssertEqual((rejResp["result"] as? [String: Any])?["isError"] as? Bool, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: disposable.path))

        // Confirmed live execution moves file to Trash.
        let execResp = try sendAndRead(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "ferro_execute_cleanup", "arguments": ["plan_token": liveToken, "dry_run": false, "confirm": true]]])
        XCTAssertEqual((execResp["result"] as? [String: Any])?["isError"] as? Bool, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: disposable.path))

        // Token replay is rejected.
        let replayResp = try sendAndRead(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "ferro_execute_cleanup", "arguments": ["plan_token": liveToken, "dry_run": false, "confirm": true]]])
        XCTAssertEqual((replayResp["result"] as? [String: Any])?["isError"] as? Bool, true)

        try inH.close()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
    }

    func testPlaybookTrialStartsStopsAndRefusesUnknownFolders() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_trial_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func call(_ id: Int, _ arguments: [String: Any]) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "method": "tools/call",
             "params": ["name": "ferro_sentinel_playbooks", "arguments": arguments]]
        }
        let replies = try runSession(binary: locateMcpBinary(), messages: [
            call(1, ["action": "decide", "path": "/x", "decision": "keep"]),
            call(2, ["action": "start_trial"]),
            call(3, ["action": "decide", "path": "/x", "decision": "keep"]),
            call(4, ["action": "stop_trial"]),
        ], extraEnv: ["FERRODISK_SENTINEL_HOME": home.path])
        func reply(_ id: Int) throws -> (isError: Bool, trial: [String: Any]?) {
            let result = try XCTUnwrap(replies[id]?["result"] as? [String: Any])
            let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "{}"
            let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            return ((result["isError"] as? Bool) ?? false, json?["trial"] as? [String: Any])
        }
        XCTAssertTrue(try reply(1).isError)
        XCTAssertEqual(try reply(2).trial?["running"] as? Bool, true)
        XCTAssertEqual(try reply(2).trial?["days_left"] as? Int, 14)
        XCTAssertTrue(try reply(3).isError, "Only suggested folders can be decided on")
        XCTAssertEqual(try reply(4).trial?["running"] as? Bool, false)
    }

    func testSentinelMcpSixToolsEndToEndWithApprovalAndConfirmGates() throws {
        let binary = try locateMcpBinary()
        let fakeHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_sentinel_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bundledDir = repoRoot.appendingPathComponent("sentinel-profiles", isDirectory: true)

        // Seed a cache folder to verify dry-run simulation
        let demoCache = fakeHome.appendingPathComponent("Library/Caches/demo-mcp-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: demoCache, withIntermediateDirectories: true)
        let cacheBlob = demoCache.appendingPathComponent("artifact.bin")
        try Data(repeating: 0x42, count: 8192).write(to: cacheBlob)
        let oldDate = Date().addingTimeInterval(-96 * 3600)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: demoCache.path)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: cacheBlob.path)

        // Seed a pending proposal in sentinel-proposals.json
        let appSupport = fakeHome.appendingPathComponent("Library/Application Support/FerroDisk", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let proposalsURL = appSupport.appendingPathComponent("sentinel-proposals.json")
        let seededProposalJson = """
        [
          {
            "createdAt": "2026-12-29T10:00:00Z",
            "draftProfile": {
              "action": { "kind": "notify_only" },
              "budget": { "cooldown_minutes": 360, "max_bytes_per_run": 21474836480, "max_files_per_run": 50000 },
              "category": "caches",
              "config_ui": [
                { "control": "segmented", "key_path": "mode", "label": "Operating Mode", "options": ["observe_only", "auto_trash", "guarded_reclaim"] }
              ],
              "enabled": false,
              "guards": { "exclude_globs": [], "min_age_hours": 24, "require_git_clean_merged": false, "require_no_open_handles": false, "require_on_ac_power": false },
              "id": "learned-mcp-cache",
              "mode": "observe_only",
              "name": "Watch MCP Cache",
              "origin": "learned_approved",
              "priority": 60,
              "schema_version": 1,
              "triggers": [
                { "kind": "path_watch", "path_glob": "~/Library/Caches/demo-mcp-*" }
              ]
            },
            "evidence": {
              "kind": "recurring_growth_hotspot",
              "observedCount": 3,
              "sourcePaths": ["\(demoCache.path)"],
              "summary": "demo-mcp-cache grew 3 times",
              "timestamps": ["2026-12-29T10:00:00Z"],
              "totalBytes": 8192,
              "totalInodes": 2
            },
            "id": "prop_mcp_001",
            "patternSignature": "sig_mcp_001",
            "previewBlockedCount": 0,
            "previewBytes": 8192,
            "previewMatchCount": 1,
            "state": "pending_approval",
            "updatedAt": "2026-12-29T10:00:00Z"
          }
        ]
        """
        try seededProposalJson.write(to: proposalsURL, atomically: true, encoding: .utf8)

        let env = [
            "FERRODISK_SENTINEL_HOME": fakeHome.path,
            "FERRODISK_SENTINEL_PROFILES_DIR": bundledDir.path,
        ]

        let validToml = """
        schema_version = 1
        id = "mcp-custom-cache"
        name = "MCP Custom Snapshot"
        category = "snapshots"
        enabled = true
        priority = 30
        mode = "observe_only"
        origin = "user"

        [[triggers]]
        kind = "path_watch"
        path_glob = "~/Library/Caches/demo-mcp-*"

        [guards]
        min_age_hours = 12
        require_git_clean_merged = false
        require_no_open_handles = false
        require_on_ac_power = false
        exclude_globs = []

        [action]
        kind = "notify_only"
        adapter = ""

        [budget]
        max_bytes_per_run = 1073741824
        max_files_per_run = 5000
        cooldown_minutes = 60
        """

        let badShellToml = validToml + "\nshell = \"rm -rf ~\"\n"

        let byId = try runSession(
            binary: binary,
            messages: [
                ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": "ferro_sentinel_status", "arguments": [String: Any]()]],
                ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "ferro_sentinel_profiles", "arguments": ["action": "create", "toml": badShellToml]]],
                ["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "ferro_sentinel_profiles", "arguments": ["action": "create", "toml": validToml]]],
                ["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "ferro_sentinel_simulate", "arguments": ["profile_id": "mcp-custom-cache"]]],
                ["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "ferro_sentinel_generate_profile", "arguments": ["prompt": "Watch my ByteDesk snapshot folders and alert if they grow past 10 GB in a day, never touch secrets"]]],
                ["jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": ["name": "ferro_sentinel_proposals", "arguments": ["action": "approve", "proposal_id": "prop_mcp_001", "confirm": false]]],
                ["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "ferro_sentinel_service", "arguments": ["action": "enable", "confirm": false]]],
                ["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "ferro_sentinel_service", "arguments": ["action": "status"]]],
            ],
            extraEnv: env
        )

        func parsePayload(_ map: [Int: [String: Any]], _ id: Int) throws -> (isError: Bool, json: [String: Any]) {
            let res = try XCTUnwrap(map[id]?["result"] as? [String: Any])
            let isErr = (res["isError"] as? Bool) ?? false
            let text = (((res["content"] as? [[String: Any]])?.first?["text"]) as? String) ?? "{}"
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            return (isErr, obj)
        }

        // 1. Status defaults OFF + observe_only + bundled profiles loaded
        let st = try parsePayload(byId, 1)
        XCTAssertFalse(st.isError)
        XCTAssertEqual(st.json["is_enabled"] as? Bool, false)
        XCTAssertEqual(st.json["global_mode"] as? String, "observe_only")
        XCTAssertGreaterThanOrEqual((st.json["profile_count"] as? Int) ?? 0, 10)
        XCTAssertEqual(st.json["pending_proposal_count"] as? Int, 1)

        // 2. Shell injection in TOML is rejected fail-closed
        let badCreate = try parsePayload(byId, 2)
        XCTAssertTrue(badCreate.isError)

        // 3. Valid profile create succeeds
        let goodCreate = try parsePayload(byId, 3)
        XCTAssertFalse(goodCreate.isError)
        XCTAssertEqual(goodCreate.json["profile_id"] as? String, "mcp-custom-cache")

        // 4. Dry-run simulation matches demo cache and leaves disk untouched
        let sim = try parsePayload(byId, 4)
        XCTAssertFalse(sim.isError)
        XCTAssertEqual(sim.json["dry_run"] as? Bool, true)
        XCTAssertEqual(sim.json["matched_count"] as? Int, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheBlob.path))

        // 5. Generate profile returns draft ONLY (never writes to profiles dir)
        let gen = try parsePayload(byId, 5)
        XCTAssertFalse(gen.isError)
        XCTAssertEqual(gen.json["draft_only"] as? Bool, true)
        XCTAssertFalse(((gen.json["toml"] as? String) ?? "").isEmpty)
        let userProfilesDir = fakeHome.appendingPathComponent(".config/ferrodisk/sentinel/profiles", isDirectory: true)
        let generatedFiles = (try? FileManager.default.contentsOfDirectory(atPath: userProfilesDir.path)) ?? []
        XCTAssertFalse(generatedFiles.contains { $0.contains("bytedesk") })

        // 6. Proposal approve WITHOUT confirm=true is rejected and writes NO TOML
        let unconfirmedApprove = try parsePayload(byId, 6)
        XCTAssertTrue(unconfirmedApprove.isError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: userProfilesDir.appendingPathComponent("learned-mcp-cache.toml").path))

        // 7. Proposal approve WITH confirm=true writes learned-mcp-cache.toml in observe_only mode
        let approveReplies = try runSession(
            binary: binary,
            messages: [
                ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "ferro_sentinel_proposals", "arguments": ["action": "approve", "proposal_id": "prop_mcp_001", "confirm": true]]],
            ],
            extraEnv: env
        )
        let confirmedApprove = try parsePayload(approveReplies, 7)
        XCTAssertFalse(confirmedApprove.isError)
        XCTAssertEqual(confirmedApprove.json["mode"] as? String, "observe_only")
        XCTAssertEqual(confirmedApprove.json["origin"] as? String, "learned_approved")
        XCTAssertTrue(FileManager.default.fileExists(atPath: userProfilesDir.appendingPathComponent("learned-mcp-cache.toml").path))

        // 8. Service enable WITHOUT confirm=true is rejected
        let unconfirmedSvc = try parsePayload(byId, 8)
        XCTAssertTrue(unconfirmedSvc.isError)

        // 9. Service status succeeds read-only
        let svcStatus = try parsePayload(byId, 9)
        XCTAssertFalse(svcStatus.isError)
        XCTAssertNotNil(svcStatus.json["service_status"])
    }

    func testRecipesReportKnownFoldersAndRemoveNothing() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_recipes_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let module = home.appendingPathComponent("Library/Caches/go-build/00/entry")
        let custom = home.appendingPathComponent(".config/ferrodisk/sentinel/recipes/broken.toml")
        for file in [module, custom] {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: file, atomically: true, encoding: .utf8)
        }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let replies = try runSession(
            binary: try locateMcpBinary(),
            messages: [["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                        "params": ["name": "ferro_sentinel_recipes", "arguments": [String: Any]()]]],
            extraEnv: [
                "FERRODISK_SENTINEL_HOME": home.path,
                "FERRODISK_SENTINEL_RECIPES_DIR": repository.appendingPathComponent("sentinel-recipes").path,
                "FERRODISK_RULES_DIR": repository.appendingPathComponent("rules/filesystem/macos").path,
            ])
        let result = try XCTUnwrap(replies[1]?["result"] as? [String: Any])
        XCTAssertNotEqual(result["isError"] as? Bool, true)
        let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])

        XCTAssertEqual(payload["report_only"] as? Bool, true)
        XCTAssertGreaterThan(try XCTUnwrap(payload["recipe_count"] as? Int), 30)
        let found = try XCTUnwrap(payload["found"] as? [[String: Any]])
        XCTAssertEqual(found.map { $0["id"] as? String }, ["go"])
        XCTAssertEqual(found.first?["state"] as? String, "unmeasured", "There is no saved index in this home")
        XCTAssertEqual((payload["rejected_files"] as? [Any])?.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: module.path))
    }

    func testInvestigatorWaitsForTheUserToChooseAModel() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro_mcp_investigate_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let choice = home.appendingPathComponent(".config/ferrodisk/sentinel/model.json")

        func call(_ arguments: [String: Any]) throws -> (isError: Bool, payload: [String: Any]) {
            let replies = try runSession(
                binary: try locateMcpBinary(),
                messages: [["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                            "params": ["name": "ferro_sentinel_investigate", "arguments": arguments]]],
                extraEnv: ["FERRODISK_SENTINEL_HOME": home.path])
            let result = try XCTUnwrap(replies[1]?["result"] as? [String: Any])
            let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
            return (result["isError"] as? Bool == true,
                    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]))
        }

        let first = try call(["action": "run"])
        XCTAssertTrue(first.isError)
        XCTAssertEqual(first.payload["needs_model_choice"] as? Bool, true)
        XCTAssertNotNil(first.payload["options"] as? [Any])

        XCTAssertTrue(try call(["action": "choose", "provider": "claude", "model": "haiku"]).isError, "Needs confirm")
        XCTAssertTrue(try call(["action": "choose", "provider": "claude", "model": "--x", "confirm": true]).isError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: choice.path))

        XCTAssertFalse(try call(["action": "choose", "provider": "claude", "model": "haiku", "confirm": true]).isError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: choice.path))

        // This home has no saved index, so there is nothing to ask the model about.
        let second = try call(["action": "run"])
        XCTAssertTrue(second.isError)
        XCTAssertNil(second.payload["needs_model_choice"])
        XCTAssertTrue((second.payload["error"] as? String)?.contains("index") == true)
    }

    func testRecipesCleanOnlyAfterTheUserAgrees() throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ferro_mcp_allow_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        for path in ["out/CACHEDIR.TAG", "work/file", "Library/Caches/go-build/a"] {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "Signature: 8a477f597d28d172789f06886806bc55".write(to: file, atomically: true, encoding: .utf8)
        }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()

        func call(_ arguments: [String: Any], tool: String = "ferro_sentinel_recipes") throws -> (isError: Bool, payload: [String: Any]) {
            let replies = try runSession(
                binary: try locateMcpBinary(),
                messages: [["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": arguments]]],
                extraEnv: [
                    "FERRODISK_SENTINEL_HOME": home.path,
                    "FERRODISK_SENTINEL_RECIPES_DIR": repository.appendingPathComponent("sentinel-recipes").path,
                    "FERRODISK_RULES_DIR": repository.appendingPathComponent("rules/filesystem/macos").path,
                ])
            let result = try XCTUnwrap(replies[1]?["result"] as? [String: Any])
            let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
            return (result["isError"] as? Bool == true,
                    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]))
        }
        func go() throws -> [String: Any] {
            try XCTUnwrap((try call([:]).payload["found"] as? [[String: Any]])?.first { $0["id"] as? String == "go" })
        }

        XCTAssertEqual(try go()["cleans_by_itself"] as? Bool, false)
        let unconfirmed = try call(["action": "allow", "recipe_ids": ["go"]])
        XCTAssertTrue(unconfirmed.isError, "Needs confirm")
        let goFolders = [home.path + "/Library/Caches/go-build", home.path + "/go/pkg/mod/cache/download"]
        XCTAssertEqual((unconfirmed.payload["would_clean"] as? [[String: Any]])?.first?["folders"] as? [String], goFolders)
        XCTAssertTrue(try call(["action": "allow", "recipe_ids": ["docker"], "confirm": true]).isError, "Always asks")
        XCTAssertTrue(try call(["action": "allow", "recipe_ids": ["nope"], "confirm": true]).isError)
        XCTAssertEqual(try go()["cleans_by_itself"] as? Bool, false)

        let allowed = try call(["action": "allow", "recipe_ids": ["go"], "confirm": true])
        XCTAssertEqual(allowed.payload["allowed"] as? [String], ["go"])
        XCTAssertEqual((allowed.payload["still_needed"] as? [String])?.count, 2, "The guard is off and only observes")
        XCTAssertEqual(try go()["cleans_by_itself"] as? Bool, true)

        // As if an update had added the second folder.
        try Data(#"{"go":{"folders":["\#(goFolders[0])"]}}"#.utf8)
            .write(to: home.appendingPathComponent(".config/ferrodisk/sentinel/recipe-permissions.json"))
        let waiting = try XCTUnwrap((try call([:]).payload["needs_new_answer"] as? [[String: Any]])?.first)
        XCTAssertEqual(waiting["id"] as? String, "go")
        XCTAssertEqual(waiting["new_folders"] as? [String], [goFolders[1]])
        XCTAssertEqual(try go()["cleans_by_itself"] as? Bool, false)
        XCTAssertEqual(try call(["action": "stop", "recipe_ids": ["go"]]).payload["allowed"] as? [String], [])

        let work = home.appendingPathComponent("work").path
        XCTAssertTrue(try call(["action": "remember", "path": work, "treatment": "ask", "note": "x"]).isError, "Needs confirm")
        XCTAssertTrue(
            try call(["action": "remember", "path": work, "treatment": "clean", "note": "x", "confirm": true]).isError, "No proof")
        XCTAssertFalse(
            try call(["action": "remember", "path": work, "treatment": "keep", "note": "Mine.", "confirm": true]).isError)
        let cache = try call([
            "action": "remember", "path": home.appendingPathComponent("out").path, "treatment": "clean",
            "note": "It builds again.", "confirm": true,
        ])
        XCTAssertFalse(cache.isError)
        XCTAssertEqual(cache.payload["allowed"] as? [String], [try XCTUnwrap(cache.payload["recipe_id"] as? String)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Caches/go-build/a").path))

        let draft = try call(["action": "draft", "goal": "Tidy up"], tool: "ferro_sentinel_playbooks")
        XCTAssertTrue(draft.isError)
        XCTAssertEqual(draft.payload["needs_model_choice"] as? Bool, true)
    }
}
