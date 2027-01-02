import AppKit
import SwiftUI
import XCTest
import FerroDiskScanner
@testable import FerroDisk

final class SystemRefreshTests: XCTestCase {
    func testInitialProcessSampleHasUsableCPUOrderBeforePreviousRanksExist() {
        let rows = [0.1, 10.2, 3.4].enumerated().map { id, cpu in
            LiveProcessRow(id: id, name: "sample", cpu: cpu, memMB: 1, ioMBs: 0, isProtected: false, path: "")
        }
        let first = FerroAppModel.stabilizeProcessList(previous: [], incoming: rows)
        XCTAssertEqual(first.map(\.id), [1, 2, 0])
        XCTAssertEqual(FerroAppModel.stabilizeProcessList(previous: first, incoming: rows), first)
    }

    @MainActor
    func testAppSnapshotRetainsScaleAndResolvesSelectionAgainstFilter() {
        let model = FerroAppModel(startServices: false)
        model.installedApps = [("Z", 300), ("B", 100), ("A", 90)].map { name, bytes in
            InstalledAppRecord(id: name, name: name, path: name, bundleId: "example.\(name)", totalBytes: Int64(bytes), footprints: [])
        }
        model.setAppSortMode("name")
        let snapshot = model.appSnapshot(query: "", selectedID: "Z")
        XCTAssertEqual(snapshot.rows.map(\.name), ["A", "B", "Z"])
        XCTAssertEqual(snapshot.selected?.id, "Z")
        let filtered = model.appSnapshot(query: "example.B", selectedID: "Z")
        XCTAssertNil(filtered.selected, "A filter must not choose another app")
        XCTAssertNil(model.appSnapshot(query: "", selectedID: nil).selected, "Nobody has chosen an app yet")
        XCTAssertEqual(filtered.maxBytes, 300)
        XCTAssertNil(model.appSnapshot(query: "empty", selectedID: "Z").selected)
    }

    @MainActor
    func testLeavingAIKeepsManualScanAndNeverStartsUnrelatedIndexes() {
        let model = FerroAppModel(startServices: false)
        model.activeScreen = "ai_core"
        model.hydrateDetectiveContextIfNeeded()
        XCTAssertFalse(model.isScanningApps)
        XCTAssertFalse(model.isScanningStartup)
        XCTAssertFalse(model.isCheckingHealth)
        model.cancelOpportunisticDevScan()
        XCTAssertFalse(model.isScanningDevFootprints)
        model.scanDevFootprints()
        model.cancelOpportunisticDevScan()
        XCTAssertTrue(model.isScanningDevFootprints)
        model.shutdown()
    }

    @MainActor
    func testAppIndexPresentsColdAndWarmBatchesWithoutBlockingLayout() {
        _ = NSApplication.shared
        let model = FerroAppModel(startServices: false)
        model.installedApps = (0..<600).map { id in
            let path = "/Applications/Example-\(id).app"
            return InstalledAppRecord(id: path, name: "App \(id)", path: path, bundleId: "com.example.\(id)",
                                      totalBytes: Int64(600 - id) * 500_000, footprints: [])
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: FerroRootShell(model: model).environment(\.uiTheme, model.theme))
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        for screen in ["system_apps", "system_startup", "system_apps"] {
            let duration = ContinuousClock().measure {
                model.activePillar = "system"
                model.activeScreen = screen
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            XCTAssertLessThan(duration, Duration.milliseconds(250), "Layout on \(screen) took \(duration)")
        }
    }

    @MainActor
    func testVoicePreviewDefersWhileRefreshingCatalog() {
        let model = FerroAppModel(startServices: false)
        model.isLoadingVoiceProfiles = true
        model.loadVoicePreview(for: .detectiveChat)
        XCTAssertFalse(model.isLoadingVoicePreview)
    }

    func testAlreadyCancelledFootprintScanDoesNotEnumerateRoots() {
        let result = DevFootprintDetective.scan(
            options: .init(extraRoots: [NSTemporaryDirectory()]),
            isCancelled: { true }
        )
        XCTAssertTrue(result.rootsScanned.isEmpty)
        XCTAssertTrue(result.findings.isEmpty)
    }

    func testLaunchAgentMetadataIsParsedBeforeStatusCheck() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".plist")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("""
        <plist version="1.0"><dict>
        <key>Label</key><string>test.example</string>
        <key>Disabled</key><true/>
        <key>RunAtLoad</key><true/>
        <key>ProgramArguments</key><array><string>/bin/echo</string></array>
        </dict></plist>
        """.utf8).write(to: file)
        let item = LiveSystemEngine.startupItem(path: file.path, stage: "agent", isProtected: false)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(item.name, "test.example")
        XCTAssertEqual(item.program, "/bin/echo")
        XCTAssertFalse(item.enabled)
        XCTAssertEqual(item.moment, .login)
        let updated = FerroAppModel.enrichStartupItems([item], running: "PID\tStatus\tLabel\n12\t0\ttest.example", disabled: "\"test.example\" => enabled", system: "")
        XCTAssertEqual(updated.first?.pid, 12)
        XCTAssertEqual(updated.first?.program, "/bin/echo")
        XCTAssertTrue(try XCTUnwrap(updated.first).enabled)
    }

    func testHealthPublishesBeforeSlowProbesAndSharesResults() async {
        actor Log {
            var commands: [String] = []
            var snapshots: [[HealthDiagnosticTile]] = []
            func record(_ value: String) { commands.append(value) }
            func publish(_ value: [HealthDiagnosticTile]) { snapshots.append(value) }
        }
        let log = Log()
        let report = await LiveSystemEngine.shared.runHealthDiagnostics(fullDiskAccess: true, probe: { command, args in
            await log.record(command)
            if command.hasSuffix("/diskutil") { return .output(args.last == "/" ? "Part of Whole: disk1" : "SMART Status: Verified") }
            if command.hasSuffix("/tmutil") { return .output("com.apple.TimeMachine.test") }
            if command.hasSuffix("/mdutil") { return .timedOut }
            return .output("FileVault is On")
        }, onProgress: { await log.publish($0) })
        let commands = await log.commands
        let partials = await log.snapshots
        XCTAssertTrue(partials.contains { $0.contains { $0.id == "swap" } && $0.count < 6 })
        XCTAssertEqual(commands.filter { $0.hasSuffix("/tmutil") }.count, 1)
        XCTAssertEqual(commands.filter { $0.hasSuffix("/diskutil") }.count, 2)
        XCTAssertEqual(report.snapshots, ["com.apple.TimeMachine.test"])
        XCTAssertTrue(report.ssdSummary.contains("Verified"))
        XCTAssertEqual(report.tiles.first { $0.id == "spotlight" }?.value, "Timed out")
        XCTAssertEqual(report.tiles.count, 6)
    }

    func testSlowSystemHelperTimesOut() async {
        let result = await LiveSystemEngine.systemProbe("/bin/sleep", ["5"], timeout: 0.5)
        XCTAssertEqual(result, .timedOut)
    }
}
