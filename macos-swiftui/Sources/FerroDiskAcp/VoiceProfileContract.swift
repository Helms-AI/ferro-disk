import Foundation
import os

// MARK: - Canonical `voice-profile@0.1` Contract Models (Matches Workshop SPIKernel Field-for-Field)

/// Output channel for `voice-profile@0.1::render-directives`.
public enum VoiceChannel: String, Codable, Equatable, Sendable, CaseIterable {
    case chat
    case cli
    case docs
    case speech
    case email
}

/// Content classification for `voice-profile@0.1::transform-text` and `audit-text`.
public enum VoiceContentType: String, Codable, Equatable, Sendable, CaseIterable {
    case procedural
    case descriptive
    case summary
    case general
}

/// Severity level for `voice-profile@0.1::audit-text` violations.
public enum VoiceAuditSeverity: String, Codable, Equatable, Sendable {
    case info
    case warn
    case error
}

/// Structured specification returned by `voice-profile@0.1::get-profile`.
public struct VoiceProfileSpec: Codable, Equatable, Sendable, Identifiable {
    public var id: String { profileId }

    public let profileId: String
    public let name: String
    public let standard: String
    public let version: String?
    public let tone: String
    public let pace: String
    public let readingGradeTarget: Double
    public let maxSentenceWords: Int
    public let activeVoiceRequired: Bool
    public let jargonPolicy: String
    public let formattingRules: [String]
    public let principles: [String]

    public init(
        profileId: String,
        name: String,
        standard: String,
        version: String? = nil,
        tone: String,
        pace: String,
        readingGradeTarget: Double,
        maxSentenceWords: Int,
        activeVoiceRequired: Bool,
        jargonPolicy: String,
        formattingRules: [String],
        principles: [String]
    ) {
        self.profileId = profileId
        self.name = name
        self.standard = standard
        self.version = version
        self.tone = tone
        self.pace = pace
        self.readingGradeTarget = readingGradeTarget
        self.maxSentenceWords = maxSentenceWords
        self.activeVoiceRequired = activeVoiceRequired
        self.jargonPolicy = jargonPolicy
        self.formattingRules = formattingRules
        self.principles = principles
    }
}

/// Registered voice profile entry from the shared `voice-profile@0.1` catalog.
public struct VoiceProfileEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String { providerId }

    public let providerId: String
    public let name: String
    public let priority: Int
    public let features: [String]
    public let spec: VoiceProfileSpec
    public let isActive: Bool
    public let usedFallback: Bool

    public init(
        providerId: String,
        name: String,
        priority: Int,
        features: [String],
        spec: VoiceProfileSpec,
        isActive: Bool,
        usedFallback: Bool = false
    ) {
        self.providerId = providerId
        self.name = name
        self.priority = priority
        self.features = features
        self.spec = spec
        self.isActive = isActive
        self.usedFallback = usedFallback
    }
}

/// Ready-to-inject AI prompt directives returned by `voice-profile@0.1::render-directives`.
public struct VoiceDirectivesResult: Codable, Equatable, Sendable {
    public let profileId: String
    public let standard: String
    public let systemPrompt: String
    public let doRules: [String]
    public let dontRules: [String]
    public let checklist: [String]
    public let providerId: String?
    public let usedFallback: Bool

    public init(
        profileId: String,
        standard: String,
        systemPrompt: String,
        doRules: [String],
        dontRules: [String],
        checklist: [String],
        providerId: String? = nil,
        usedFallback: Bool = false
    ) {
        self.profileId = profileId
        self.standard = standard
        self.systemPrompt = systemPrompt
        self.doRules = doRules
        self.dontRules = dontRules
        self.checklist = checklist
        self.providerId = providerId
        self.usedFallback = usedFallback
    }
}

/// Readability metrics returned by `voice-profile@0.1::transform-text`.
public struct VoiceTextMetrics: Codable, Equatable, Sendable {
    public let wordCountBefore: Int
    public let wordCountAfter: Int
    public let sentenceCountBefore: Int
    public let sentenceCountAfter: Int
    public let avgSentenceWordsBefore: Double
    public let avgSentenceWordsAfter: Double
    public let estimatedGradeBefore: Double
    public let estimatedGradeAfter: Double
    public let readingTimeSecAfter: Double

    public init(
        wordCountBefore: Int,
        wordCountAfter: Int,
        sentenceCountBefore: Int,
        sentenceCountAfter: Int,
        avgSentenceWordsBefore: Double,
        avgSentenceWordsAfter: Double,
        estimatedGradeBefore: Double,
        estimatedGradeAfter: Double,
        readingTimeSecAfter: Double
    ) {
        self.wordCountBefore = wordCountBefore
        self.wordCountAfter = wordCountAfter
        self.sentenceCountBefore = sentenceCountBefore
        self.sentenceCountAfter = sentenceCountAfter
        self.avgSentenceWordsBefore = avgSentenceWordsBefore
        self.avgSentenceWordsAfter = avgSentenceWordsAfter
        self.estimatedGradeBefore = estimatedGradeBefore
        self.estimatedGradeAfter = estimatedGradeAfter
        self.readingTimeSecAfter = readingTimeSecAfter
    }
}

/// Deterministic rewrite result returned by `voice-profile@0.1::transform-text`.
public struct VoiceTransformResult: Codable, Equatable, Sendable {
    public let profileId: String
    public let standard: String
    public let originalText: String
    public let transformedText: String
    public let appliedRules: [String]
    public let metrics: VoiceTextMetrics
    public let providerId: String?
    public let usedFallback: Bool

    public init(
        profileId: String,
        standard: String,
        originalText: String,
        transformedText: String,
        appliedRules: [String],
        metrics: VoiceTextMetrics,
        providerId: String? = nil,
        usedFallback: Bool = false
    ) {
        self.profileId = profileId
        self.standard = standard
        self.originalText = originalText
        self.transformedText = transformedText
        self.appliedRules = appliedRules
        self.metrics = metrics
        self.providerId = providerId
        self.usedFallback = usedFallback
    }
}

/// Single rule violation returned by `voice-profile@0.1::audit-text`.
public struct VoiceAuditViolation: Codable, Equatable, Sendable {
    public let ruleId: String
    public let severity: VoiceAuditSeverity
    public let message: String
    public let excerpt: String?
    public let suggestion: String?

    public init(
        ruleId: String,
        severity: VoiceAuditSeverity,
        message: String,
        excerpt: String? = nil,
        suggestion: String? = nil
    ) {
        self.ruleId = ruleId
        self.severity = severity
        self.message = message
        self.excerpt = excerpt
        self.suggestion = suggestion
    }
}

/// Summary metrics returned by `voice-profile@0.1::audit-text`.
public struct VoiceAuditMetrics: Codable, Equatable, Sendable {
    public let wordCount: Int
    public let sentenceCount: Int
    public let avgSentenceWords: Double
    public let maxSentenceWordsFound: Int
    public let estimatedGrade: Double

    public init(
        wordCount: Int,
        sentenceCount: Int,
        avgSentenceWords: Double,
        maxSentenceWordsFound: Int,
        estimatedGrade: Double
    ) {
        self.wordCount = wordCount
        self.sentenceCount = sentenceCount
        self.avgSentenceWords = avgSentenceWords
        self.maxSentenceWordsFound = maxSentenceWordsFound
        self.estimatedGrade = estimatedGrade
    }
}

/// Conformance audit result returned by `voice-profile@0.1::audit-text`.
public struct VoiceAuditResult: Codable, Equatable, Sendable {
    public let profileId: String
    public let standard: String
    public let score: Double
    public let passed: Bool
    public let violations: [VoiceAuditViolation]
    public let metrics: VoiceAuditMetrics
    public let providerId: String?
    public let usedFallback: Bool

    public init(
        profileId: String,
        standard: String,
        score: Double,
        passed: Bool,
        violations: [VoiceAuditViolation],
        metrics: VoiceAuditMetrics,
        providerId: String? = nil,
        usedFallback: Bool = false
    ) {
        self.profileId = profileId
        self.standard = standard
        self.score = score
        self.passed = passed
        self.violations = violations
        self.metrics = metrics
        self.providerId = providerId
        self.usedFallback = usedFallback
    }
}

/// Built-in fail-open fallback for `voice-profile@0.1` when zero providers are bound.
public protocol VoiceProfileFallback: Sendable {
    func listProfiles() -> [VoiceProfileEntry]
    func getProfile(providerID: String?) -> VoiceProfileSpec
    func renderDirectives(
        audience: String,
        channel: VoiceChannel,
        task: String?,
        intensity: Double,
        providerID: String?
    ) -> VoiceDirectivesResult
}

/// Deterministic ISO 24495-1:2023 Plain Language fallback matching Workshop's `WorkshopVoiceProfileFallback`.
public struct FerroVoiceProfileFallback: VoiceProfileFallback {
    public init() {}

    private static let defaultSpec = VoiceProfileSpec(
        profileId: "iso-24495-plain-english",
        name: "ISO 24495-1:2023 Plain Language",
        standard: "ISO 24495-1:2023",
        version: "0.1.0",
        tone: "clear-direct-helpful",
        pace: "measured",
        readingGradeTarget: 8.0,
        maxSentenceWords: 20,
        activeVoiceRequired: true,
        jargonPolicy: "plain-everyday",
        formattingRules: [
            "Lead with the main point first.",
            "Keep sentences under 20 words.",
            "Use bullet lists for parallel items.",
        ],
        principles: [
            "Relevant: give readers only what they need.",
            "Findable: structure output for quick scanning.",
            "Understandable: use active voice and everyday words.",
            "Usable: state concrete next actions.",
        ]
    )

    public func listProfiles() -> [VoiceProfileEntry] {
        [
            VoiceProfileEntry(
                providerId: Self.defaultSpec.profileId,
                name: Self.defaultSpec.name,
                priority: 120,
                features: ["get-profile", "render-directives"],
                spec: Self.defaultSpec,
                isActive: true,
                usedFallback: true
            )
        ]
    }

    public func getProfile(providerID: String?) -> VoiceProfileSpec {
        Self.defaultSpec
    }

    public func renderDirectives(
        audience: String,
        channel: VoiceChannel,
        task: String?,
        intensity: Double,
        providerID: String?
    ) -> VoiceDirectivesResult {
        let taskSuffix = task.map { " Task: \($0)." } ?? ""
        return VoiceDirectivesResult(
            profileId: Self.defaultSpec.profileId,
            standard: Self.defaultSpec.standard,
            systemPrompt: "Write in ISO 24495-1 Plain Language for \(audience) on \(channel.rawValue). Lead with the main point, use active voice, and keep sentences under 20 words.\(taskSuffix)",
            doRules: Self.defaultSpec.formattingRules,
            dontRules: [
                "Do not bury the conclusion.",
                "Do not use undefined jargon.",
            ],
            checklist: [
                "Main point appears first?",
                "Active voice used throughout?",
            ],
            providerId: nil,
            usedFallback: true
        )
    }
}

// MARK: - Strictly-Typed Harness SPI 0.2 Wire Types (NDJSON)

public enum VoiceSpiJsonValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([VoiceSpiJsonValue])
    case object([String: VoiceSpiJsonValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([VoiceSpiJsonValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: VoiceSpiJsonValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(b): try container.encode(b)
        case let .int(i): try container.encode(i)
        case let .double(d): try container.encode(d)
        case let .string(s): try container.encode(s)
        case let .array(a): try container.encode(a)
        case let .object(o): try container.encode(o)
        }
    }

    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }
}

public struct VoiceSpiProviderError: Error, Codable, Equatable, Sendable, LocalizedError {
    public let code: String
    public let message: String
    public let retryable: Bool?

    public init(code: String, message: String, retryable: Bool? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }

    public var errorDescription: String? {
        "[\(code)] \(message)"
    }
}

public struct VoiceSpiExecConfig: Codable, Equatable, Sendable {
    public let command: String
    public let args: [String]?
    public let timeoutMs: Int?

    public init(command: String, args: [String]? = nil, timeoutMs: Int? = nil) {
        self.command = command
        self.args = args
        self.timeoutMs = timeoutMs
    }
}

public struct VoiceSpiProviderDescriptor: Codable, Equatable, Sendable, Identifiable {
    public let spiVersion: String?
    public let contract: String
    public let contractVersion: String
    public let id: String
    public let name: String?
    public let version: String?
    public let enabled: Bool?
    public let priority: Int?
    public let features: [String]?
    public let transport: String
    public let exec: VoiceSpiExecConfig?

    public init(
        spiVersion: String? = VoiceProfilePort.spiVersion,
        contract: String,
        contractVersion: String,
        id: String,
        name: String? = nil,
        version: String? = nil,
        enabled: Bool? = true,
        priority: Int? = 100,
        features: [String]? = nil,
        transport: String = "exec",
        exec: VoiceSpiExecConfig? = nil
    ) {
        self.spiVersion = spiVersion
        self.contract = contract
        self.contractVersion = contractVersion
        self.id = id
        self.name = name
        self.version = version
        self.enabled = enabled
        self.priority = priority
        self.features = features
        self.transport = transport
        self.exec = exec
    }

    public var effectiveEnabled: Bool { enabled ?? true }
    public var effectivePriority: Int { priority ?? 100 }
}

public struct VoiceSpiWireRequest: Codable, Equatable, Sendable {
    public let spi: String
    public let id: String
    public let contract: String?
    public let op: String
    public let params: [String: VoiceSpiJsonValue]?

    public init(
        spi: String = VoiceProfilePort.spiVersion,
        id: String,
        contract: String? = nil,
        op: String,
        params: [String: VoiceSpiJsonValue]? = nil
    ) {
        self.spi = spi
        self.id = id
        self.contract = contract
        self.op = op
        self.params = params
    }
}

public struct VoiceSpiWireResponse: Codable, Equatable, Sendable {
    public let spi: String
    public let id: String
    public let ok: Bool
    public let provider: String?
    public let contractVersion: String?
    public let result: VoiceSpiJsonValue?
    public let error: VoiceSpiProviderError?

    public init(
        spi: String = VoiceProfilePort.spiVersion,
        id: String,
        ok: Bool,
        provider: String? = nil,
        contractVersion: String? = nil,
        result: VoiceSpiJsonValue? = nil,
        error: VoiceSpiProviderError? = nil
    ) {
        self.spi = spi
        self.id = id
        self.ok = ok
        self.provider = provider
        self.contractVersion = contractVersion
        self.result = result
        self.error = error
    }
}

public protocol VoiceSpiTransport: Sendable {
    func invoke(
        descriptor: VoiceSpiProviderDescriptor,
        op: String,
        params: [String: VoiceSpiJsonValue]
    ) throws -> VoiceSpiWireResponse
}

// MARK: - Host Exec Transport (Compatible with Workshop HostSpiTransport)

public struct HostVoiceSpiTransport: VoiceSpiTransport {
    public static let maxResponseBytes = 4_194_304
    public static let defaultTimeoutMs = 5_000
    public static let minTimeoutMs = 100
    public static let maxTimeoutMs = 30_000

    private let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public func invoke(
        descriptor: VoiceSpiProviderDescriptor,
        op: String,
        params: [String: VoiceSpiJsonValue]
    ) throws -> VoiceSpiWireResponse {
        guard descriptor.transport == "exec", let exec = descriptor.exec else {
            throw VoiceSpiProviderError(
                code: "UNAVAILABLE",
                message: "Unsupported voice provider transport \(descriptor.transport) for \(descriptor.id)"
            )
        }
        let executableURL = URL(fileURLWithPath: exec.command)
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw VoiceSpiProviderError(
                code: "UNAVAILABLE",
                message: "Voice provider command is not executable: \(descriptor.id)"
            )
        }

        let requestId = UUID().uuidString
        let request = VoiceSpiWireRequest(
            spi: VoiceProfilePort.spiVersion,
            id: requestId,
            contract: descriptor.contract,
            op: op,
            params: params
        )
        var requestData = try JSONEncoder().encode(request)
        requestData.append(0x0A)

        let timeoutMs = min(Self.maxTimeoutMs, max(Self.minTimeoutMs, exec.timeoutMs ?? Self.defaultTimeoutMs))
        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = executableURL
        proc.arguments = exec.args ?? []
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.environment = buildChildEnvironment(executableURL: executableURL)

        let outputBuffer = OSAllocatedUnfairLock<Data>(initialState: Data())
        let finishedSemaphore = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            finishedSemaphore.signal()
        }

        do {
            try proc.run()
        } catch {
            throw VoiceSpiProviderError(code: "INTERNAL", message: error.localizedDescription)
        }

        let readGroup = DispatchGroup()
        readGroup.enter()
        let outHandle = outPipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            defer { readGroup.leave() }
            while true {
                let chunk = outHandle.availableData
                if chunk.isEmpty { break }
                let exceeded = outputBuffer.withLock { data -> Bool in
                    if data.count + chunk.count > Self.maxResponseBytes {
                        return true
                    }
                    data.append(chunk)
                    return false
                }
                if exceeded { break }
            }
        }

        try? inPipe.fileHandleForWriting.write(contentsOf: requestData)
        try? inPipe.fileHandleForWriting.close()

        let waitResult = finishedSemaphore.wait(timeout: .now() + .milliseconds(timeoutMs))
        if waitResult == .timedOut {
            if proc.isRunning { proc.terminate() }
            throw VoiceSpiProviderError(
                code: "TIMEOUT",
                message: "Voice provider \(descriptor.id)::\(op) timed out after \(timeoutMs)ms",
                retryable: true
            )
        }

        _ = readGroup.wait(timeout: .now() + .seconds(1))
        let rawData = outputBuffer.withLock { $0 }
        let rawOutput = String(decoding: rawData, as: UTF8.self)
        let responses = try Self.parseExecResponses(rawOutput)
        guard let matched = responses.first(where: { $0.id == requestId }) ?? responses.first else {
            throw VoiceSpiProviderError(
                code: "BAD_RESPONSE",
                message: "Empty NDJSON response from \(descriptor.id)"
            )
        }
        return VoiceSpiWireResponse(
            spi: matched.spi,
            id: matched.id,
            ok: matched.ok,
            provider: matched.provider ?? descriptor.id,
            contractVersion: matched.contractVersion ?? descriptor.contractVersion,
            result: matched.result,
            error: matched.error
        )
    }

    public static func parseExecResponses(_ rawOutput: String) throws -> [VoiceSpiWireResponse] {
        let lines = rawOutput
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        var parsed: [VoiceSpiWireResponse] = []
        for line in lines {
            guard let data = line.data(using: .utf8) else { continue }
            if let direct = try? decoder.decode(VoiceSpiWireResponse.self, from: data) {
                parsed.append(direct)
                continue
            }
            if let value = try? decoder.decode(VoiceSpiJsonValue.self, from: data),
               case var .object(dict) = value,
               dict["ok"] != nil,
               dict["spi"] == nil {
                dict["spi"] = .string(VoiceProfilePort.spiVersion)
                let normalizedData = try encoder.encode(VoiceSpiJsonValue.object(dict))
                if let normalized = try? decoder.decode(VoiceSpiWireResponse.self, from: normalizedData) {
                    parsed.append(normalized)
                }
            }
        }
        return parsed
    }

    private func buildChildEnvironment(executableURL: URL) -> [String: String] {
        let home = homeDirectory.path
        let candidatePaths = [
            executableURL.deletingLastPathComponent().path,
            "/opt/homebrew/opt/node@24/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        var seen = Set<String>()
        let mergedPath = candidatePaths.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = mergedPath
        env["HOME"] = home
        return env
    }
}

// MARK: - Host Registry Discovery (`~/.config/harness-spi/`)

private struct VoiceSpiBindingsFile: Decodable, Sendable {
    struct ContractBinding: Decodable, Sendable {
        let provider: String?
        let enabled: Bool?
    }

    let contracts: [String: ContractBinding]?
}

// MARK: - Strictly Typed Fail-Open `voice-profile@0.1` Port

public struct VoiceProfilePort: Sendable {
    public static let contract = "voice-profile@0.1"
    public static let spiVersion = "0.2"

    private struct DirectivesWirePayload: Decodable {
        let profileId: String
        let standard: String
        let systemPrompt: String
        let doRules: [String]
        let dontRules: [String]
        let checklist: [String]
    }

    private struct TransformWirePayload: Decodable {
        let profileId: String
        let standard: String
        let originalText: String
        let transformedText: String
        let appliedRules: [String]
        let metrics: VoiceTextMetrics
    }

    private struct AuditWirePayload: Decodable {
        let profileId: String
        let standard: String
        let score: Double
        let passed: Bool
        let violations: [VoiceAuditViolation]
        let metrics: VoiceAuditMetrics
    }

    private let transport: any VoiceSpiTransport
    private let spiHome: URL
    private let injectedProviders: [VoiceSpiProviderDescriptor]?
    private let injectedPinnedProvider: String?
    private let injectedContractDisabled: Bool?
    private let fallback: any VoiceProfileFallback

    public init(
        transport: any VoiceSpiTransport = HostVoiceSpiTransport(),
        spiHome: URL? = nil,
        injectedProviders: [VoiceSpiProviderDescriptor]? = nil,
        pinnedProvider: String? = nil,
        contractDisabled: Bool? = nil,
        fallback: any VoiceProfileFallback = FerroVoiceProfileFallback()
    ) {
        self.transport = transport
        self.spiHome = spiHome ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("harness-spi", isDirectory: true)
        self.injectedProviders = injectedProviders
        self.injectedPinnedProvider = pinnedProvider
        self.injectedContractDisabled = contractDisabled
        self.fallback = fallback
    }

    public func listProfiles() -> [VoiceProfileEntry] {
        let resolved = loadEnabledProvidersAndPin()
        if resolved.contractDisabled {
            return []
        }
        guard !resolved.providers.isEmpty else {
            return fallback.listProfiles()
        }

        var entries: [VoiceProfileEntry] = []
        for provider in resolved.providers {
            guard let response = try? transport.invoke(
                descriptor: provider,
                op: "get-profile",
                params: [:]
            ),
                  response.ok,
                  let result = response.result,
                  let spec = try? result.decode(VoiceProfileSpec.self) else {
                continue
            }
            entries.append(
                VoiceProfileEntry(
                    providerId: provider.id,
                    name: spec.name,
                    priority: provider.effectivePriority,
                    features: provider.features ?? [],
                    spec: spec,
                    isActive: false,
                    usedFallback: false
                )
            )
        }

        guard !entries.isEmpty else {
            return fallback.listProfiles()
        }

        // Mark pinned provider active if it loaded cleanly; otherwise promote top healthy provider.
        let activeId: String
        if let pin = resolved.pinnedProvider, entries.contains(where: { $0.providerId == pin }) {
            activeId = pin
        } else {
            activeId = entries[0].providerId
        }

        return entries.map { entry in
            VoiceProfileEntry(
                providerId: entry.providerId,
                name: entry.name,
                priority: entry.priority,
                features: entry.features,
                spec: entry.spec,
                isActive: entry.providerId == activeId,
                usedFallback: entry.usedFallback
            )
        }
    }

    public func getProfile(providerID: String? = nil) -> VoiceProfileSpec {
        let candidates = orderedCandidates(explicitProvider: providerID)
        for provider in candidates {
            guard let response = try? transport.invoke(
                descriptor: provider,
                op: "get-profile",
                params: [:]
            ),
                  response.ok,
                  let result = response.result,
                  let spec = try? result.decode(VoiceProfileSpec.self) else {
                continue
            }
            return spec
        }
        return fallback.getProfile(providerID: providerID)
    }

    public func renderDirectives(
        audience: String = "general",
        channel: VoiceChannel = .chat,
        task: String? = nil,
        intensity: Double = 1.0,
        providerID: String? = nil
    ) -> VoiceDirectivesResult {
        var params: [String: VoiceSpiJsonValue] = [
            "audience": .string(audience),
            "channel": .string(channel.rawValue),
            "intensity": .double(intensity),
        ]
        if let task {
            params["task"] = .string(task)
        }
        for provider in orderedCandidates(explicitProvider: providerID) {
            guard let response = try? transport.invoke(
                descriptor: provider,
                op: "render-directives",
                params: params
            ),
                  response.ok,
                  let result = response.result,
                  let decoded = try? result.decode(DirectivesWirePayload.self) else {
                continue
            }
            return VoiceDirectivesResult(
                profileId: decoded.profileId,
                standard: decoded.standard,
                systemPrompt: decoded.systemPrompt,
                doRules: decoded.doRules,
                dontRules: decoded.dontRules,
                checklist: decoded.checklist,
                providerId: provider.id,
                usedFallback: false
            )
        }
        return fallback.renderDirectives(
            audience: audience,
            channel: channel,
            task: task,
            intensity: intensity,
            providerID: providerID
        )
    }

    public func transformText(
        _ text: String,
        audience: String = "general",
        contentType: VoiceContentType = .general,
        providerID: String? = nil
    ) -> VoiceTransformResult? {
        let params: [String: VoiceSpiJsonValue] = [
            "text": .string(text),
            "audience": .string(audience),
            "contentType": .string(contentType.rawValue),
        ]
        let candidates = orderedCandidates(explicitProvider: providerID)
        guard let provider = candidates.first(where: { ($0.features ?? []).contains("transform-text") }),
              let response = try? transport.invoke(
                descriptor: provider,
                op: "transform-text",
                params: params
              ),
              response.ok,
              let result = response.result,
              let decoded = try? result.decode(TransformWirePayload.self) else {
            return nil
        }
        return VoiceTransformResult(
            profileId: decoded.profileId,
            standard: decoded.standard,
            originalText: decoded.originalText,
            transformedText: decoded.transformedText,
            appliedRules: decoded.appliedRules,
            metrics: decoded.metrics,
            providerId: provider.id,
            usedFallback: false
        )
    }

    public func auditText(
        _ text: String,
        contentType: VoiceContentType = .general,
        providerID: String? = nil
    ) -> VoiceAuditResult? {
        let params: [String: VoiceSpiJsonValue] = [
            "text": .string(text),
            "contentType": .string(contentType.rawValue),
        ]
        let candidates = orderedCandidates(explicitProvider: providerID)
        guard let provider = candidates.first(where: { ($0.features ?? []).contains("audit-text") }),
              let response = try? transport.invoke(
                descriptor: provider,
                op: "audit-text",
                params: params
              ),
              response.ok,
              let result = response.result,
              let decoded = try? result.decode(AuditWirePayload.self) else {
            return nil
        }
        return VoiceAuditResult(
            profileId: decoded.profileId,
            standard: decoded.standard,
            score: decoded.score,
            passed: decoded.passed,
            violations: decoded.violations,
            metrics: decoded.metrics,
            providerId: provider.id,
            usedFallback: false
        )
    }

    private func orderedCandidates(explicitProvider: String?) -> [VoiceSpiProviderDescriptor] {
        let resolved = loadEnabledProvidersAndPin()
        guard !resolved.contractDisabled, !resolved.providers.isEmpty else { return [] }
        if let explicitProvider {
            return resolved.providers.filter { $0.id == explicitProvider }
        }
        if let pin = resolved.pinnedProvider,
           let pinnedIdx = resolved.providers.firstIndex(where: { $0.id == pin }) {
            var ordered = resolved.providers
            let target = ordered.remove(at: pinnedIdx)
            ordered.insert(target, at: 0)
            return ordered
        }
        return resolved.providers
    }

    private func loadEnabledProvidersAndPin() -> (providers: [VoiceSpiProviderDescriptor], pinnedProvider: String?, contractDisabled: Bool) {
        if let injected = injectedProviders {
            let enabled = sortProviders(injected.filter { $0.contract == Self.contract && $0.effectiveEnabled })
            return (enabled, injectedPinnedProvider, injectedContractDisabled ?? false)
        }

        let bindingsURL = spiHome.appendingPathComponent("bindings.json")
        var pin: String? = injectedPinnedProvider
        var disabled = injectedContractDisabled ?? false
        if let data = try? Data(contentsOf: bindingsURL),
           let bindings = try? JSONDecoder().decode(VoiceSpiBindingsFile.self, from: data),
           let contractBinding = bindings.contracts?[Self.contract] {
            if contractBinding.enabled == false {
                disabled = true
            }
            if pin == nil {
                pin = contractBinding.provider
            }
        }
        if disabled {
            return ([], pin, true)
        }

        let providersDir = spiHome
            .appendingPathComponent("contracts", isDirectory: true)
            .appendingPathComponent(Self.contract, isDirectory: true)
            .appendingPathComponent("providers", isDirectory: true)
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: providersDir, includingPropertiesForKeys: nil) else {
            return ([], pin, false)
        }
        let decoder = JSONDecoder()
        var descriptors: [VoiceSpiProviderDescriptor] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let desc = try? decoder.decode(VoiceSpiProviderDescriptor.self, from: data),
                  desc.contract == Self.contract,
                  desc.effectiveEnabled else {
                continue
            }
            descriptors.append(desc)
        }
        return (sortProviders(descriptors), pin, false)
    }

    private func sortProviders(_ list: [VoiceSpiProviderDescriptor]) -> [VoiceSpiProviderDescriptor] {
        list.sorted { lhs, rhs in
            if lhs.effectivePriority != rhs.effectivePriority {
                return lhs.effectivePriority > rhs.effectivePriority
            }
            return lhs.id < rhs.id
        }
    }
}

// MARK: - FerroDisk Voice Surfaces, Bindings & Preferences Persistence

public enum FerroVoiceSurface: String, Codable, Equatable, Hashable, Sendable, CaseIterable, Identifiable {
    case detectiveChat
    case auditBriefs

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .detectiveChat: return "AI Detective Chat"
        case .auditBriefs: return "Audit & Cleanup Briefs"
        }
    }

    public var subtitle: String {
        switch self {
        case .detectiveChat: return "Live investigation replies, tool explanations, and cleanup proposals."
        case .auditBriefs: return "Storage summaries, reclaim recommendations, and system diagnostics."
        }
    }

    public var symbol: String {
        switch self {
        case .detectiveChat: return "bubble.left.and.text.bubble.right"
        case .auditBriefs: return "doc.text.magnifyingglass"
        }
    }

    public var defaultChannel: VoiceChannel {
        switch self {
        case .detectiveChat: return .chat
        case .auditBriefs: return .docs
        }
    }

    public var defaultAudience: String { "macOS user" }

    public var sampleDraft: String {
        switch self {
        case .detectiveChat:
            return "It is important to note that in order to utilize the available storage space, old build caches should be verified and cleaned prior to commencing another large Xcode compilation."
        case .auditBriefs:
            return "Please be advised that approximately 84 GB of developer caches were found during our inspection. In order to recover sufficient space, stale simulator runtimes should be removed prior to updating macOS."
        }
    }
}

/// Exact same binding contract as Workshop's `VoiceSurfaceBinding`.
public enum VoiceSurfaceBinding: Codable, Equatable, Hashable, Sendable {
    case inheritSystemDefault
    case explicit(providerID: String)
    case disabled

    public var explicitProviderID: String? {
        if case .explicit(let providerID) = self {
            return providerID
        }
        return nil
    }

    public var storageKey: String {
        switch self {
        case .inheritSystemDefault: return "default"
        case .explicit(let providerID): return "provider:\(providerID)"
        case .disabled: return "disabled"
        }
    }
}

public struct FerroVoiceProfilePreferences: Codable, Equatable, Hashable, Sendable {
    public var detectiveChat: VoiceSurfaceBinding
    public var auditBriefs: VoiceSurfaceBinding

    public init(
        detectiveChat: VoiceSurfaceBinding = .inheritSystemDefault,
        auditBriefs: VoiceSurfaceBinding = .inheritSystemDefault
    ) {
        self.detectiveChat = detectiveChat
        self.auditBriefs = auditBriefs
    }

    public func binding(for surface: FerroVoiceSurface) -> VoiceSurfaceBinding {
        switch surface {
        case .detectiveChat: return detectiveChat
        case .auditBriefs: return auditBriefs
        }
    }

    public mutating func setBinding(_ binding: VoiceSurfaceBinding, for surface: FerroVoiceSurface) {
        switch surface {
        case .detectiveChat: detectiveChat = binding
        case .auditBriefs: auditBriefs = binding
        }
    }
}

public struct VoiceProfilePreview: Codable, Equatable, Sendable {
    public let directives: VoiceDirectivesResult
    public let sample: VoiceTransformResult?

    public init(directives: VoiceDirectivesResult, sample: VoiceTransformResult?) {
        self.directives = directives
        self.sample = sample
    }
}

public struct FerroVoicePreferencesPersistence: Sendable {
    public static var defaultURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("FerroDisk", isDirectory: true)
            .appendingPathComponent("voice-profile-settings.json")
    }

    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultURL
    }

    public func load() -> FerroVoiceProfilePreferences {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(FerroVoiceProfilePreferences.self, from: data) else {
            return FerroVoiceProfilePreferences()
        }
        return decoded
    }

    public func save(_ preferences: FerroVoiceProfilePreferences) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(preferences) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
