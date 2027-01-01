import FerroDiskAcp
import FerroDiskScanner
import XCTest
@testable import FerroDisk

@MainActor
final class AIProposalCacheTests: XCTestCase {
    func testRestoredConversationKeepsReceiptsButRequiresNewTargets() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ScreenStateCacheStore(directoryURL: root)
        let path = root.appendingPathComponent("fixture.log").path
        let pending = AcpCleanupProposal(id: "pending", title: "Old target", scope: "cleanup",
                                         targetPaths: [path], estimatedBytes: 12, riskLabel: "Safe", reason: "Old scan")
        let receipt = AcpCleanupProposal(id: "done", title: "Preview", scope: "cleanup",
                                         targetPaths: [path], estimatedBytes: 12, riskLabel: "Safe", reason: "Previewed",
                                         status: .dryRunComplete)
        let message = AiChatMessage(isUser: false, text: "Saved reply", proposals: [pending, receipt])
        let finding = DevFootprintFinding(id: "dev", label: "Build", path: path, category: .buildArtifact,
                                          safety: .safeRebuildable, allocatedBytes: 12, modifiedAt: .now, staleDays: 0,
                                          reason: "Build", rebuildHint: "", impactScore: 1, canProposeCleanup: true)
        let report = DevFootprintReport(scannedAt: .now, durationMs: 1, rootsScanned: [root.path], findings: [finding])
        await cache.save(ScreenCacheRegistry.aiStudio, payload: AiStudioCachePayload(
            devFootprintReport: report, messages: [message], transportLabel: "Local"
        ))
        let target = CleanupTargetItem(id: "log", label: "Logs", path: path, bytes: 12, fileCount: 1, enabled: true)
        let stratum = StrataScanResult(id: "logs", icon: "doc", title: "Logs", subtitle: "",
                                      paths: [path], bytes: 12, fileCount: 1)
        await cache.save(ScreenCacheRegistry.storageCleanup, payload: StorageCleanupCachePayload(
            volume: .unknown, strata: [stratum], strataTargets: ["logs": [target]], cleanupRuleCatalog: []
        ))
        let model = FerroAppModel(screenCache: cache, startServices: false)
        model.aiMutationsOn = true
        await model.hydrateStartupCaches()
        let restored = try XCTUnwrap(model.aiMessages.first)
        XCTAssertEqual(restored.text, message.text)
        XCTAssertEqual(restored.proposals.map(\.status), [.blocked, .dryRunComplete])
        XCTAssertEqual(model.devFootprintReport?.findings.first?.path, path)
        XCTAssertFalse(model.buildProposalCandidateSummary().contains(path))
        XCTAssertTrue(model.synthesizeLocalProposals(for: "build").isEmpty)
        XCTAssertTrue(model.synthesizeLocalProposals(for: "logs").isEmpty)
        XCTAssertEqual(model.buildSystemDossier().devFindings.first?.canProposeCleanup, false)

        try Data("fresh".utf8).write(to: URL(fileURLWithPath: path))
        let identity = try XCTUnwrap(FileIdentity.read(path: path))
        model.applyCleanupSurvey(CleanupSurvey(strata: [stratum], targets: ["logs": [target]],
                                               identities: [path: identity], skippedCount: 0))
        XCTAssertEqual(model.synthesizeLocalProposals(for: "logs").first?.targetPaths, [path])
    }
}
