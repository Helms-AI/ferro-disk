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
    ]

    private static let expectedPrompts: Set<String> = [
        "ferro_low_disk_rescue",
        "ferro_dev_environment_cleanup",
        "ferro_duplicate_cleanup",
        "ferro_system_health_audit",
        "ferro_unaccounted_space_detective",
    ]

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

    private func runSession(binary: URL, messages: [[String: Any]]) throws -> [Int: [String: Any]] {
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.executableURL = binary
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()

        let inHandle = inPipe.fileHandleForWriting
        for msg in messages {
            try writeMessage(msg, to: inHandle)
        }
        try inHandle.close()

        let stdoutData = outPipe.fileHandleForReading.readDataToEndOfFile()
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
        XCTAssertEqual((initRes?["serverInfo"] as? [String: Any])?["version"] as? String, "0.4.0")
        XCTAssertNotNil(byId[2]?["result"])

        let tools = (byId[3]?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        XCTAssertEqual(tools.count, 15)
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
}
