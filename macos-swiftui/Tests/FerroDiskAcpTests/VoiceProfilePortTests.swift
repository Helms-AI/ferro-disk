import Foundation
import XCTest
@testable import FerroDiskAcp

final class VoiceProfilePortTests: XCTestCase {
    private struct MockVoiceTransport: VoiceSpiTransport {
        typealias Handler = @Sendable (VoiceSpiProviderDescriptor, [String: VoiceSpiJsonValue]) throws -> VoiceSpiJsonValue
        let handlers: [String: [String: Handler]]

        func invoke(
            descriptor: VoiceSpiProviderDescriptor,
            op: String,
            params: [String: VoiceSpiJsonValue]
        ) throws -> VoiceSpiWireResponse {
            guard let handler = handlers[descriptor.id]?[op] else {
                return VoiceSpiWireResponse(
                    spi: VoiceProfilePort.spiVersion,
                    id: UUID().uuidString,
                    ok: false,
                    provider: descriptor.id,
                    contractVersion: descriptor.contractVersion,
                    error: VoiceSpiProviderError(code: "UNSUPPORTED_OP", message: "No handler for \(descriptor.id)::\(op)")
                )
            }
            do {
                let value = try handler(descriptor, params)
                return VoiceSpiWireResponse(
                    spi: VoiceProfilePort.spiVersion,
                    id: UUID().uuidString,
                    ok: true,
                    provider: descriptor.id,
                    contractVersion: descriptor.contractVersion,
                    result: value
                )
            } catch let err as VoiceSpiProviderError {
                return VoiceSpiWireResponse(
                    spi: VoiceProfilePort.spiVersion,
                    id: UUID().uuidString,
                    ok: false,
                    provider: descriptor.id,
                    contractVersion: descriptor.contractVersion,
                    error: err
                )
            }
        }
    }

    private func makeDescriptor(
        id: String,
        name: String,
        priority: Int,
        features: [String] = ["get-profile", "render-directives", "transform-text", "audit-text"],
        enabled: Bool = true
    ) -> VoiceSpiProviderDescriptor {
        VoiceSpiProviderDescriptor(
            spiVersion: VoiceProfilePort.spiVersion,
            contract: VoiceProfilePort.contract,
            contractVersion: "0.1.0",
            id: id,
            name: name,
            version: "0.1.0",
            enabled: enabled,
            priority: priority,
            features: features,
            transport: "exec",
            exec: nil
        )
    }

    private func makeTransport(failCraft: Bool = false) -> MockVoiceTransport {
        MockVoiceTransport(handlers: [
            "iso-24495-plain-english": [
                "get-profile": { _, _ in
                    .object([
                        "profileId": .string("iso-24495-plain-english"),
                        "name": .string("ISO 24495-1:2023 Plain Language"),
                        "standard": .string("ISO 24495-1:2023"),
                        "version": .string("0.1.0"),
                        "tone": .string("clear-direct"),
                        "pace": .string("measured"),
                        "readingGradeTarget": .double(8.0),
                        "maxSentenceWords": .int(20),
                        "activeVoiceRequired": .bool(true),
                        "jargonPolicy": .string("plain-everyday"),
                        "formattingRules": .array([.string("Lead with the main point.")]),
                        "principles": .array([.string("Relevant and clear.")]),
                    ])
                },
                "render-directives": { _, params in
                    let channel = params["channel"]?.stringValue ?? "chat"
                    return .object([
                        "profileId": .string("iso-24495-plain-english"),
                        "standard": .string("ISO 24495-1:2023"),
                        "systemPrompt": .string("Use ISO 24495-1 Plain Language for \(channel)."),
                        "doRules": .array([.string("Use active voice.")]),
                        "dontRules": .array([.string("Avoid undefined jargon.")]),
                        "checklist": .array([.string("Main point first?")]),
                    ])
                },
                "transform-text": { _, params in
                    let text = params["text"]?.stringValue ?? ""
                    return .object([
                        "profileId": .string("iso-24495-plain-english"),
                        "standard": .string("ISO 24495-1:2023"),
                        "originalText": .string(text),
                        "transformedText": .string("Plain: \(text)"),
                        "appliedRules": .array([.string("active-voice")]),
                        "metrics": .object([
                            "wordCountBefore": .int(10),
                            "wordCountAfter": .int(6),
                            "sentenceCountBefore": .int(1),
                            "sentenceCountAfter": .int(1),
                            "avgSentenceWordsBefore": .double(10.0),
                            "avgSentenceWordsAfter": .double(6.0),
                            "estimatedGradeBefore": .double(12.0),
                            "estimatedGradeAfter": .double(7.5),
                            "readingTimeSecAfter": .double(2.0),
                        ]),
                    ])
                },
                "audit-text": { _, _ in
                    .object([
                        "profileId": .string("iso-24495-plain-english"),
                        "standard": .string("ISO 24495-1:2023"),
                        "score": .double(0.92),
                        "passed": .bool(true),
                        "violations": .array([
                            .object([
                                "ruleId": .string("max-sentence-words"),
                                "severity": .string("warn"),
                                "message": .string("Sentence is slightly long."),
                                "excerpt": .string("In order to utilize..."),
                                "suggestion": .string("Use 'to use'."),
                            ])
                        ]),
                        "metrics": .object([
                            "wordCount": .int(14),
                            "sentenceCount": .int(1),
                            "avgSentenceWords": .double(14.0),
                            "maxSentenceWordsFound": .int(14),
                            "estimatedGrade": .double(8.2),
                        ]),
                    ])
                },
            ],
            "executive-bluf": [
                "get-profile": { _, _ in
                    .object([
                        "profileId": .string("executive-bluf"),
                        "name": .string("Executive BLUF"),
                        "standard": .string("Executive BLUF"),
                        "version": .string("0.1.0"),
                        "tone": .string("decisive"),
                        "pace": .string("brisk"),
                        "readingGradeTarget": .double(9.0),
                        "maxSentenceWords": .int(18),
                        "activeVoiceRequired": .bool(true),
                        "jargonPolicy": .string("domain-precise"),
                        "formattingRules": .array([.string("Lead with outcome.")]),
                        "principles": .array([.string("Decision first.")]),
                    ])
                },
                "render-directives": { _, params in
                    let channel = params["channel"]?.stringValue ?? "chat"
                    return .object([
                        "profileId": .string("executive-bluf"),
                        "standard": .string("Executive BLUF"),
                        "systemPrompt": .string("Use Executive BLUF for \(channel)."),
                        "doRules": .array([.string("Outcome in line 1.")]),
                        "dontRules": .array([.string("Never bury the conclusion.")]),
                        "checklist": .array([.string("Outcome first?")]),
                    ])
                },
            ],
            "workshop-craft": [
                "get-profile": { _, _ in
                    if failCraft {
                        throw VoiceSpiProviderError(code: "UNAVAILABLE", message: "Script missing")
                    }
                    return .object([
                        "profileId": .string("workshop-craft"),
                        "name": .string("Workshop Craft"),
                        "standard": .string("Workshop Craft v1"),
                        "version": .string("1.0.0"),
                        "tone": .string("crisp-builder"),
                        "pace": .string("brisk"),
                        "readingGradeTarget": .double(9.0),
                        "maxSentenceWords": .int(18),
                        "activeVoiceRequired": .bool(true),
                        "jargonPolicy": .string("domain-precise"),
                        "formattingRules": .array([.string("Outcome first.")]),
                        "principles": .array([.string("Signal over ceremony.")]),
                    ])
                },
                "render-directives": { _, _ in
                    if failCraft {
                        throw VoiceSpiProviderError(code: "UNAVAILABLE", message: "Script missing")
                    }
                    return .object([
                        "profileId": .string("workshop-craft"),
                        "standard": .string("Workshop Craft v1"),
                        "systemPrompt": .string("Use Workshop Craft."),
                        "doRules": .array([.string("Cite exact files.")]),
                        "dontRules": .array([]),
                        "checklist": .array([]),
                    ])
                },
            ],
        ])
    }

    func testListsProfilesSortedByPriorityAndMarksPinnedSingleton() {
        let iso = makeDescriptor(id: "iso-24495-plain-english", name: "ISO", priority: 120)
        let bluf = makeDescriptor(id: "executive-bluf", name: "BLUF", priority: 100, features: ["get-profile", "render-directives"])
        let port = VoiceProfilePort(
            transport: makeTransport(),
            injectedProviders: [bluf, iso],
            pinnedProvider: "executive-bluf"
        )

        let profiles = port.listProfiles()
        XCTAssertEqual(profiles.map(\.providerId), ["iso-24495-plain-english", "executive-bluf"])
        XCTAssertEqual(profiles.first(where: \.isActive)?.providerId, "executive-bluf")
        XCTAssertFalse(profiles[0].isActive)
        XCTAssertTrue(profiles[1].isActive)
    }

    func testExplicitProviderOverrideForProfileAndDirectives() {
        let iso = makeDescriptor(id: "iso-24495-plain-english", name: "ISO", priority: 120)
        let bluf = makeDescriptor(id: "executive-bluf", name: "BLUF", priority: 100, features: ["get-profile", "render-directives"])
        let port = VoiceProfilePort(transport: makeTransport(), injectedProviders: [iso, bluf])

        let defaultDir = port.renderDirectives(channel: .cli)
        XCTAssertEqual(defaultDir.profileId, "iso-24495-plain-english")
        XCTAssertTrue(defaultDir.systemPrompt.contains("cli"))
        XCTAssertFalse(defaultDir.usedFallback)

        let overrideDir = port.renderDirectives(channel: .speech, providerID: "executive-bluf")
        XCTAssertEqual(overrideDir.profileId, "executive-bluf")
        XCTAssertTrue(overrideDir.systemPrompt.contains("speech"))
        XCTAssertEqual(overrideDir.providerId, "executive-bluf")
    }

    func testInvokesOptionalTransformAndAuditOnlyWhenAdvertised() {
        let iso = makeDescriptor(id: "iso-24495-plain-english", name: "ISO", priority: 120)
        let bluf = makeDescriptor(id: "executive-bluf", name: "BLUF", priority: 100, features: ["get-profile", "render-directives"])
        let port = VoiceProfilePort(transport: makeTransport(), injectedProviders: [iso, bluf])

        let transformed = port.transformText("In order to utilize.", contentType: .summary)
        XCTAssertEqual(transformed?.transformedText, "Plain: In order to utilize.")
        XCTAssertEqual(transformed?.metrics.wordCountAfter, 6)
        XCTAssertEqual(transformed?.usedFallback, false)

        let audit = port.auditText("In order to utilize.")
        XCTAssertEqual(audit?.passed, true)
        XCTAssertEqual(audit?.violations.count, 1)
        XCTAssertEqual(audit?.violations.first?.severity, .warn)

        XCTAssertNil(port.transformText("Hello", providerID: "executive-bluf"))
        XCTAssertNil(port.auditText("Hello", providerID: "executive-bluf"))
    }

    func testHealthyProfilesStillLoadWhenPinnedProviderFails() {
        let iso = makeDescriptor(id: "iso-24495-plain-english", name: "ISO", priority: 120)
        let craft = makeDescriptor(id: "workshop-craft", name: "Craft", priority: 115)
        let port = VoiceProfilePort(
            transport: makeTransport(failCraft: true),
            injectedProviders: [iso, craft],
            pinnedProvider: "workshop-craft"
        )

        let profiles = port.listProfiles()
        XCTAssertEqual(profiles.map(\.providerId), ["iso-24495-plain-english"])
        XCTAssertTrue(profiles[0].isActive)
        XCTAssertEqual(port.renderDirectives(channel: .chat).profileId, "iso-24495-plain-english")
    }

    func testDisabledContractPinLoadsNoProviders() {
        let iso = makeDescriptor(id: "iso-24495-plain-english", name: "ISO", priority: 120)
        let port = VoiceProfilePort(
            transport: makeTransport(),
            injectedProviders: [iso],
            contractDisabled: true
        )

        XCTAssertTrue(port.listProfiles().isEmpty)
    }

    func testFailsOpenToIsoPlainEnglishFallbackWhenNoProvidersInstalled() {
        let port = VoiceProfilePort(
            transport: makeTransport(),
            injectedProviders: [],
            fallback: FerroVoiceProfileFallback()
        )

        let profiles = port.listProfiles()
        XCTAssertEqual(profiles.count, 1)
        XCTAssertTrue(profiles[0].usedFallback)
        XCTAssertEqual(profiles[0].providerId, "iso-24495-plain-english")

        let directives = port.renderDirectives(channel: .chat)
        XCTAssertTrue(directives.usedFallback)
        XCTAssertFalse(directives.systemPrompt.isEmpty)
    }

    func testParseExecResponsesAcceptsLegacyResponseWithoutSpiField() throws {
        let legacyLine = #"{"id":"req-1","ok":true,"result":{"profileId":"workshop-craft"}}"#
        let parsed = try HostVoiceSpiTransport.parseExecResponses(legacyLine)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].spi, VoiceProfilePort.spiVersion)
        XCTAssertEqual(parsed[0].id, "req-1")
        XCTAssertTrue(parsed[0].ok)
    }

    func testPreferencesPersistenceRoundTripsBindings() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ferro-voice-prefs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("voice-profile-settings.json")

        let store = FerroVoicePreferencesPersistence(fileURL: fileURL)
        let updated = FerroVoiceProfilePreferences(
            detectiveChat: .explicit(providerID: "executive-bluf"),
            auditBriefs: .disabled
        )
        store.save(updated)

        let reloaded = FerroVoicePreferencesPersistence(fileURL: fileURL).load()
        XCTAssertEqual(reloaded, updated)
    }

    func testDossierPromptInjectsVoiceDirectivesOnlyWhenPresent() {
        let dossier = FerroSystemDossier(
            volume: DossierVolumeInfo(name: "Macintosh HD", totalBytes: 1_000_000_000_000, freeBytes: 50_000_000_000),
            telemetry: DossierTelemetryInfo(cpuPercent: 12.0, memUsedGB: 16.0, memTotalGB: 36.0, swapUsedMB: 0, diskIoMBs: 1.0, topProcesses: [])
        )
        let withoutVoice = dossier.renderDetectivePrompt(allowProposals: false, candidateSummary: "")
        XCTAssertFalse(withoutVoice.contains("=== VOICE PROFILE DIRECTIVES ==="))

        let voice = VoiceDirectivesResult(
            profileId: "executive-bluf",
            standard: "Executive BLUF",
            systemPrompt: "State the bottom line in sentence one.",
            doRules: ["Lead with reclaimable GB."],
            dontRules: ["Do not bury the answer."],
            checklist: ["Outcome first?"]
        )
        let withVoice = dossier.renderDetectivePrompt(
            allowProposals: false,
            candidateSummary: "",
            voiceDirectives: voice
        )
        XCTAssertTrue(withVoice.contains("=== VOICE PROFILE DIRECTIVES ==="))
        XCTAssertTrue(withVoice.contains("Active Voice: Executive BLUF"))
        XCTAssertTrue(withVoice.contains("State the bottom line in sentence one."))
        XCTAssertTrue(withVoice.contains("Lead with reclaimable GB."))
        XCTAssertTrue(withVoice.contains("Do not bury the answer."))
    }
}
