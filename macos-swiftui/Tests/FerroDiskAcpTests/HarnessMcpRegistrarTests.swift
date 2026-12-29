import Foundation
import XCTest
@testable import FerroDiskAcp

final class HarnessMcpRegistrarTests: XCTestCase {
    private func makeFakeHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-harness-reg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeText(_ text: String, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    private func writeHarnessMarker(home: URL, id: String, displayName: String, detected: Bool) throws {
        let url = home
            .appendingPathComponent(".config/harness-detection/harnesses", isDirectory: true)
            .appendingPathComponent("\(id).json")
        let json = """
        {"id":"\(id)","displayName":"\(displayName)","detected":\(detected ? "true" : "false")}
        """
        try writeText(json, at: url)
    }

    func testRegistersAllDetectedHarnessesIdempotentlyAndPreservesExistingEntries() throws {
        let home = try makeFakeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let detectedHarnesses: [(String, String)] = [
            ("claude", "Claude Code"),
            ("codex", "OpenAI Codex"),
            ("antigravity", "Google Antigravity"),
            ("gemini-cli", "Gemini CLI"),
            ("cursor", "Cursor"),
            ("kiro", "Kiro"),
            ("copilot", "GitHub Copilot"),
            ("opencode", "OpenCode"),
        ]
        for (id, name) in detectedHarnesses {
            try writeHarnessMarker(home: home, id: id, displayName: name, detected: true)
        }
        try writeHarnessMarker(home: home, id: "windsurf", displayName: "Windsurf", detected: false)

        // Pre-populate real-world config shapes.
        try writeText(
            #"{"theme":"dark","mcpServers":{"existing":{"type":"stdio","command":"npx","args":["existing"]}}}"#,
            at: home.appendingPathComponent(".claude.json")
        )
        try writeText(
            """
            # Top-level Codex comment
            model = "gpt-5"

            [mcp_servers.atlassian]
            url = "https://example.invalid/mcp"
            """,
            at: home.appendingPathComponent(".codex/config.toml")
        )
        // Edge case: 0-byte existing file for Antigravity.
        try writeText("", at: home.appendingPathComponent(".gemini/antigravity/mcp_config.json"))
        try writeText(#"{"mcpServers":{"agent-bus":{"command":"/bin/ab","args":["mcp"]}}}"#, at: home.appendingPathComponent(".gemini/settings.json"))
        try writeText(#"{"mcpServers":{"agent-bus":{"command":"/bin/ab","args":["mcp"]}}}"#, at: home.appendingPathComponent(".cursor/mcp.json"))
        try writeText(#"{"mcpServers":{"agent-bus":{"command":"/bin/ab","args":["mcp"]}}}"#, at: home.appendingPathComponent(".kiro/settings/mcp.json"))
        try writeText(#"{"mcpServers":{"agent-bus":{"command":"/bin/ab","args":["mcp"]}}}"#, at: home.appendingPathComponent(".copilot/mcp-config.json"))
        try writeText(#"{"model":"auto","mcp":{"agent-bus":{"type":"local","command":["/bin/ab","mcp"],"enabled":true}}}"#, at: home.appendingPathComponent(".config/opencode/opencode.json"))

        let binPath = home.appendingPathComponent(".local/bin/ferrodisk-mcp").path
        let registrar = HarnessMcpRegistrar(homeDirectory: home)

        let firstReport = registrar.registerAllDetected(binaryPath: binPath)
        XCTAssertEqual(firstReport.detectedCount, 8)
        XCTAssertEqual(firstReport.registeredCount, 8)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent(".codeium/windsurf/mcp_config.json").path))

        // Second pass must be idempotent with no duplicate TOML headers.
        let secondReport = registrar.registerAllDetected(binaryPath: binPath)
        XCTAssertEqual(secondReport.registeredCount, 8)

        let codexText = try String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertTrue(codexText.contains("# Top-level Codex comment"))
        XCTAssertTrue(codexText.contains("[mcp_servers.atlassian]"))
        let headerCount = codexText.components(separatedBy: "[mcp_servers.ferrodisk]").count - 1
        XCTAssertEqual(headerCount, 1, "Idempotent re-register must not duplicate [mcp_servers.ferrodisk]")

        let claudeJson = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(".claude.json"))) as? [String: Any]
        let claudeServers = claudeJson?["mcpServers"] as? [String: Any]
        XCTAssertNotNil(claudeServers?["existing"])
        XCTAssertNotNil(claudeServers?["ferrodisk"])

        let openCodeJson = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(".config/opencode/opencode.json"))) as? [String: Any]
        let openCodeMcp = openCodeJson?["mcp"] as? [String: Any]
        XCTAssertNotNil(openCodeMcp?["agent-bus"])
        let ferroOpenCode = openCodeMcp?["ferrodisk"] as? [String: Any]
        XCTAssertEqual(ferroOpenCode?["type"] as? String, "local")
        XCTAssertEqual(ferroOpenCode?["command"] as? [String], [binPath])
        XCTAssertEqual(ferroOpenCode?["enabled"] as? Bool, true)

        let statusReport = registrar.status(expectedBinaryPath: binPath)
        XCTAssertEqual(statusReport.registeredCount, 8)
        XCTAssertTrue(statusReport.results.filter(\.detected).allSatisfy { $0.registered && $0.commandMatches })

        // Unregister removes ONLY ferrodisk across JSON and TOML.
        _ = registrar.unregisterAll()
        let postStatus = registrar.status(expectedBinaryPath: binPath)
        XCTAssertEqual(postStatus.registeredCount, 0)
        let codexAfter = try String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertTrue(codexAfter.contains("[mcp_servers.atlassian]"))
        XCTAssertFalse(codexAfter.contains("[mcp_servers.ferrodisk]"))
        let claudeAfter = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(".claude.json"))) as? [String: Any]
        XCTAssertNotNil((claudeAfter?["mcpServers"] as? [String: Any])?["existing"])
        XCTAssertNil((claudeAfter?["mcpServers"] as? [String: Any])?["ferrodisk"])
    }

    func testInvalidNonEmptyJsonIsNeverClobbered() throws {
        let home = try makeFakeHome()
        defer { try? FileManager.default.removeItem(at: home) }

        try writeHarnessMarker(home: home, id: "cursor", displayName: "Cursor", detected: true)
        let cursorPath = home.appendingPathComponent(".cursor/mcp.json")
        let broken = "{ not valid json"
        try writeText(broken, at: cursorPath)

        let registrar = HarnessMcpRegistrar(homeDirectory: home)
        let report = registrar.registerAllDetected(binaryPath: "/tmp/ferrodisk-mcp")
        let cursorStatus = report.results.first { $0.id == "cursor" }
        XCTAssertEqual(cursorStatus?.registered, false)
        XCTAssertNotNil(cursorStatus?.error)
        XCTAssertEqual(try String(contentsOf: cursorPath, encoding: .utf8), broken)
    }
}
