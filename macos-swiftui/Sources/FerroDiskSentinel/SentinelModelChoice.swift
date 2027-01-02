import FerroDiskAcp
import FerroDiskIdentity
import Foundation

public enum SentinelModelProvider: String, Codable, Sendable, CaseIterable {
    case ollama, claude, codex
}

/// The AI model the user picked to look into unknown folders.
public struct SentinelModelChoice: Codable, Sendable, Equatable {
    public let provider: SentinelModelProvider
    public let model: String

    public init(provider: SentinelModelProvider, model: String) throws {
        // The first character keeps a name from being read as a command option.
        guard model.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}\z"#, options: .regularExpression) != nil else {
            throw SentinelModelChoiceError.invalid("That is not a model name.")
        }
        self.provider = provider
        self.model = model
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            provider: values.decode(SentinelModelProvider.self, forKey: .provider),
            model: values.decode(String.self, forKey: .model))
    }

    /// Connects to the model, or says why it can't.
    public func connect() async throws -> any PlaybookModel {
        if provider == .ollama { return try await LocalPlaybookModel.find(preferred: model) }
        guard let executable = AcpProviderCatalog.resolveExecutable(named: provider.rawValue) else {
            throw SentinelModelChoiceError.invalid("The \(provider.rawValue) command is not installed.")
        }
        return CommandLineModel(choice: self, executable: executable)
    }
}

public enum SentinelModelChoiceError: Error, Equatable, Sendable, LocalizedError {
    case notChosen
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .notChosen: return "Choose which AI model Sentinel may use first."
        case .invalid(let reason): return reason
        }
    }
}

/// Keeps the choice. There is no standard choice, so nothing runs until the user makes one.
public struct SentinelModelChoiceStore: Sendable {
    private let file: URL

    public init(homeDirectory: String = NSHomeDirectory()) {
        file = AppFolders.current.settings(home: homeDirectory).appendingPathComponent("sentinel/model.json")
    }

    public func load() throws -> SentinelModelChoice {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { throw SentinelModelChoiceError.notChosen }
        return try JSONDecoder().decode(SentinelModelChoice.self, from: data)
    }

    public func save(_ choice: SentinelModelChoice) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(choice).write(to: file, options: .atomic)
    }
}

/// A model this Mac can use now, with what the user should know before picking it.
public struct SentinelModelOption: Codable, Sendable, Equatable {
    public let provider: SentinelModelProvider
    public let model: String
    public let name: String
    public let staysOnThisMac: Bool
    public let note: String

    public static func available() async -> [SentinelModelOption] {
        let local = ((try? await LocalPlaybookModel.installed()) ?? []).map {
            SentinelModelOption(
                provider: .ollama, model: $0, name: $0, staysOnThisMac: true,
                note: "Free. Nothing leaves this Mac. It uses several gigabytes of memory while it works.")
        }
        let cloud = [
            SentinelModelOption(
                provider: .claude, model: "haiku", name: "Claude Haiku", staysOnThisMac: false,
                note: "Folder names, sizes and ages go to Anthropic through your Claude Code sign-in. It counts toward your usage."),
            SentinelModelOption(
                provider: .codex, model: "gpt-6-luna", name: "GPT-6 Luna", staysOnThisMac: false,
                note: "Folder names, sizes and ages go to OpenAI through your Codex sign-in, with your global AGENTS.md file. It counts toward your usage."),
        ]
        return local + cloud.filter { AcpProviderCatalog.resolveExecutable(named: $0.provider.rawValue) != nil }
    }
}
