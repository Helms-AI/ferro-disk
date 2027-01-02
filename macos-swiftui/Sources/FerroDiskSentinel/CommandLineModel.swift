import FerroDiskAcp
import Foundation

/// A cloud model reached through its own command, signed in as the user. It
/// runs in an empty folder with its tools off, so it knows only what we send.
public struct CommandLineModel: PlaybookModel {
    public let name: String
    private let choice: SentinelModelChoice
    private let executable: String
    private let timeout: TimeInterval

    public init(choice: SentinelModelChoice, executable: String, timeout: TimeInterval = 120) {
        self.choice = choice
        self.executable = executable
        self.timeout = timeout
        name = choice.model
    }

    public func reply(system: String, user: String, schema: Data) async throws -> String {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ferrodisk-model-\(UUID().uuidString)")
        let workplace = folder.appendingPathComponent("empty")
        try fm.createDirectory(
            at: workplace, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        let input = folder.appendingPathComponent("input"), output = folder.appendingPathComponent("output")
        let schemaFile = folder.appendingPathComponent("schema.json")
        try Data(user.utf8).write(to: input)
        try Data().write(to: output)
        try schema.write(to: schemaFile)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = choice.provider == .codex
            ? Self.codexArguments(model: name, system: system, schemaFile: schemaFile.path)
            : Self.claudeArguments(model: name, system: system, schema: String(decoding: schema, as: UTF8.self))
        process.currentDirectoryURL = workplace
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDECODE"] = nil
        environment["PATH"] = AcpProviderCatalog.defaultSearchPaths().joined(separator: ":")
        process.environment = environment
        process.standardInput = try FileHandle(forReadingFrom: input)
        process.standardOutput = try FileHandle(forWritingTo: output)
        process.standardError = FileHandle.nullDevice

        try await finish(process)
        let text = try String(contentsOf: output, encoding: .utf8)
        let answer = try choice.provider == .codex ? Self.codexAnswer(text) : Self.claudeAnswer(text)
        guard process.terminationStatus == 0 else {
            throw PlaybookModelError.failed("the command stopped with status \(process.terminationStatus)")
        }
        return answer
    }

    private func finish(_ process: Process) async throws {
        let (ended, signal) = AsyncStream.makeStream(of: Void.self)
        process.terminationHandler = { _ in signal.finish() }
        try process.run()
        let limit = timeout
        let isLate = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in ended {}
                return Task.isCancelled
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(limit))
                return true
            }
            let first = await group.next() ?? true
            group.cancelAll()
            return first
        }
        guard isLate else { return }
        process.terminate()
        throw PlaybookModelError.failed("it took too long to answer")
    }

    // MARK: Claude Code

    private static func claudeArguments(model: String, system: String, schema: String) -> [String] {
        ["-p", "--model", model, "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--safe-mode",
         "--disable-slash-commands", "--no-session-persistence", "--output-format", "json",
         "--json-schema", schema, "--system-prompt", system]
    }

    private static func claudeAnswer(_ text: String) throws -> String {
        guard let reply = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw PlaybookModelError.failed("Claude Code gave no answer")
        }
        guard reply["is_error"] as? Bool == false, let answer = reply["structured_output"] as? [String: Any] else {
            throw PlaybookModelError.failed((reply["result"] as? String) ?? "Claude Code gave no answer")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
    }

    // MARK: Codex

    /// Codex can read files in its read-only mode. Without the code mode host
    /// its one remaining tool fails, and `--strict-config` stops a version that
    /// no longer knows one of these settings.
    private static let codexFeaturesOff = [
        "shell_tool", "unified_exec", "code_mode_host", "apps", "plugins", "hooks", "view_image", "image_generation",
        "browser_use", "computer_use", "in_app_browser", "multi_agent", "tool_suggest", "sleep_tool",
        "skill_mcp_dependency_install",
    ]

    private static func codexArguments(model: String, system: String, schemaFile: String) -> [String] {
        let rules = String(decoding: (try? JSONEncoder().encode(system)) ?? Data(), as: UTF8.self)
        return ["exec", "--model", model, "--json", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral",
                "--ignore-user-config", "--ignore-rules", "--strict-config", "--no-read-memories", "--no-subagents",
                "--web-search", "disabled", "--output-schema", schemaFile]
            + codexFeaturesOff.flatMap { ["--disable", $0] }
            + ["project_doc_max_bytes=0", "skills.include_instructions=false", "include_environment_context=false",
               "include_permissions_instructions=false", "instructions=\(rules)"].flatMap { ["-c", $0] }
            + ["-"]
    }

    private struct CodexEvent: Decodable {
        struct Item: Decodable {
            let type: String
            let text: String?
        }
        struct Failure: Decodable { let message: String }
        let type: String
        let item: Item?
        let error: Failure?
    }

    private static func codexAnswer(_ text: String) throws -> String {
        var answer: String?
        for line in text.split(separator: "\n") {
            guard let event = try? JSONDecoder().decode(CodexEvent.self, from: Data(line.utf8)) else { continue }
            if event.type == "turn.failed" {
                throw PlaybookModelError.failed(event.error?.message ?? "Codex gave no reason")
            }
            guard let item = event.item else { continue }
            switch item.type {
            case "agent_message": answer = item.text
            case "reasoning", "error": continue
            default: throw PlaybookModelError.failed("it tried to use a tool (\(item.type)), so its answer was dropped")
            }
        }
        guard let answer else { throw PlaybookModelError.failed("Codex gave no answer") }
        return answer
    }
}
