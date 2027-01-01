import XCTest
import FerroDiskAcp
@testable import FerroDisk

@MainActor
final class AIReadoutTests: XCTestCase {
    func testColdAIUsesNoInventedMeasurementsAndStartsNoScans() {
        let model = FerroAppModel(startServices: false)
        let cpu = model.buildLocalTelemetryReply(for: "busy processes")
        XCTAssertFalse(cpu.text.contains("kernel_task"))
        XCTAssertFalse(cpu.text.contains("0.0%"))
        XCTAssertEqual(cpu.actionTargetScreen, "system_processes")
        let apps = model.buildLocalTelemetryReply(for: "unused apps")
        XCTAssertFalse(apps.text.contains("0 apps"))
        XCTAssertFalse(apps.text.contains("scanning"))
        for question in ["free space", "worktrees", "downloads"] {
            let text = model.buildLocalTelemetryReply(for: question).text
            XCTAssertFalse(text.contains("0 B"))
            XCTAssertFalse(text.contains("No large stale"))
        }
        let prompt = model.buildSystemDossier().renderDetectivePrompt(
            allowProposals: false, candidateSummary: "", availability: model.dossierAvailability
        )
        for invalid in ["CPU 0.0%", "0 indexed", "0/0 active", "0 local APFS", "0 B used of"] {
            XCTAssertFalse(prompt.contains(invalid), invalid)
        }
        XCTAssertFalse(model.isAnyScanRunning)
    }

    func testHealthReadoutHidesOldScoreAndSnapshotCountDuringRefresh() {
        let model = FerroAppModel(startServices: false)
        model.healthTiles = [HealthDiagnosticTile(id: "dns", icon: "network", title: "DNS", value: "Ready",
                                                  detail: "", isOptimal: true, actionLabel: nil)]
        model.healthScore = 84
        model.localSnapshots = ["old snapshot"]
        model.ssdSmartSummary = "Old SSD"
        model.isCheckingHealth = true
        XCTAssertNil(model.buildSystemDossier().health.score)
        let pending = model.buildLocalTelemetryReply(for: "health").text
        XCTAssertFalse(pending.contains("84/100"))
        XCTAssertFalse(pending.contains("Old SSD"))
        XCTAssertFalse(pending.contains("1 local"))
        model.isCheckingHealth = false
        XCTAssertEqual(model.buildSystemDossier().health.score, 84)
        XCTAssertTrue(model.buildLocalTelemetryReply(for: "health").text.contains("84/100"))
    }
}
