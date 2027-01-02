import Foundation
import XCTest
@testable import FerroDisk

final class SystemScreensTests: XCTestCase {
    private func row(_ pid: Int, started: UInt64) -> LiveProcessRow {
        LiveProcessRow(id: pid, name: "sleep", cpu: 1, memMB: 1, ioMBs: 0, isProtected: false, path: "/bin/sleep", started: started)
    }

    private func record(_ status: String, bytes: Int64 = 1_000, items: Int = 2, title: String = "Installers", scope: String = "files") -> OperationRecord {
        OperationRecord(id: UUID().uuidString, timestamp: Date(), title: title, scope: scope, reclaimedBytes: bytes,
                        itemCount: items, freeBeforeBytes: 50, freeAfterBytes: 50, status: status)
    }

    // MARK: Processes

    func testOnlyTheProcessYouChoseIsAskedToQuit() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let pid = Int(child.processIdentifier)
        let started = try XCTUnwrap(RunningProcess.start(of: pid))

        XCTAssertEqual(RunningProcess.askToQuit(row(pid, started: started &+ 1)), .alreadyEnded, "the number now belongs to another process")
        XCTAssertTrue(child.isRunning)
        XCTAssertEqual(RunningProcess.askToQuit(row(pid, started: started)), .asked)
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
        XCTAssertFalse(RunningProcess.isRunning(row(pid, started: started)))
    }

    func testNothingIsChosenUntilYouChoose() {
        let rows = [row(10, started: 1), row(11, started: 2)]
        XCTAssertNil(ProcessChoice.current(nil, in: rows))
        XCTAssertEqual(ProcessChoice.current(row(11, started: 2), in: rows)?.id, 11)
        let gone = ProcessChoice.current(row(12, started: 3), in: rows)
        XCTAssertEqual(gone?.id, 12, "a process that left the list isn’t replaced by another")
        let reused = ProcessChoice.current(row(11, started: 9), in: rows)
        XCTAssertEqual(reused?.started, 9)
    }

    func testSortingKeepsWhenAProcessStarted() {
        XCTAssertEqual(FerroAppModel.stabilizeProcessList(previous: [], incoming: [row(10, started: 77)]).first?.started, 77)
    }

    // MARK: Activity

    func testFreeSpaceIsWhatWasMeasured() {
        let moved = OperationRecord.trashed(id: "op", title: "Installers", scope: "files", items: 1, bytes: 900, freeBefore: 100, freeAfter: 100)
        XCTAssertEqual(moved.freeAfterBytes, 100, "files in the Trash still take space")
        XCTAssertEqual(moved.sentence, "1 item went to the Trash. You get the space when you empty the Trash.")
    }

    @MainActor
    func testDryRunsDontCountAsCleaned() {
        let records = [record("Dry Run", bytes: 5_000), record("Verified", bytes: 300), record("Observed", bytes: 70)]
        XCTAssertEqual(OperationRecord.cleanedBytes(records), 300)
        XCTAssertEqual(FerroAppModel.computeDailyTotals(from: records, days: 1), [300])
    }

    func testAnEntrySaysWhatHappened() {
        XCTAssertEqual(record("Dry Run").sentence, "A dry run. Nothing was moved. It would move 2 items to the Trash.")
        XCTAssertEqual(record("No Changes", bytes: 0, items: 0).sentence, "No file was moved.")
        let told = record("Observed", bytes: 0, title: "Sentinel Observe & Alert (2 alerts)", scope: "sentinel")
        XCTAssertEqual(told.plainTitle, "Sentinel told you about 2 items")
        XCTAssertEqual(told.sentence, "Sentinel only told you. No file was changed.")
        XCTAssertEqual(record("Completed", title: "Sentinel Guarded Reclaim (2 items)", scope: "sentinel").plainTitle, "Sentinel cleaned up 2 items")
        XCTAssertEqual(record("Dry Run", title: "Sentinel Dry-Run Simulation (2 matches)", scope: "sentinel").plainTitle, "Sentinel tried its jobs")
        XCTAssertEqual(record("Completed", title: "MCP Cleanup · Old builds").plainTitle, "Old builds")
        XCTAssertEqual(record("Completed", title: "MCP Cleanup · Old builds").author, "An agent")
    }

    // MARK: Large files

    func testTheHeadlineSaysWhenTheListIsCut() {
        XCTAssertEqual(LargeFilesHeadline.text(listed: 1, matching: 1, size: "80 MB", minimumMB: 50), "1 file of 50 MB or more, 80 MB")
        XCTAssertEqual(LargeFilesHeadline.text(listed: 12, matching: 12, size: "34 GB", minimumMB: 1024), "12 files of 1 GB or more, 34 GB")
        XCTAssertEqual(LargeFilesHeadline.text(listed: 2_000, matching: 2_000, size: "1 TB", minimumMB: 50), "The \(2_000.formatted()) largest files. There can be more.")
        XCTAssertEqual(LargeFilesHeadline.text(listed: 200, matching: 900, size: "1 TB", minimumMB: 50), "The 200 largest of 900 files")
    }

    // MARK: Health

    func testHealthOnlyCountsWhatItChecked() async {
        let day = (0..<24).map { "com.apple.TimeMachine.2027-01-01-\(String(format: "%02d", $0))0000.local" }.joined(separator: "\n")
        let report = await LiveSystemEngine.shared.runHealthDiagnostics(fullDiskAccess: true, swapMB: 0, probe: { command, args in
            if command.hasSuffix("/diskutil") { return .output(args.last == "/" ? "Part of Whole: disk1" : "SMART Status: Failing") }
            if command.hasSuffix("/tmutil") { return .output(day) }
            if command.hasSuffix("/mdutil") { return .output("Indexing enabled.") }
            return .output("FileVault is On.")
        }, onProgress: { _ in })
        XCTAssertEqual(report.tiles.map(\.id), ["ssd", "filevault", "fda", "spotlight", "snapshots", "swap"], "always in the same order")
        let byId = Dictionary(uniqueKeysWithValues: report.tiles.map { ($0.id, $0) })
        XCTAssertEqual(byId["snapshots"]?.isOptimal, true, "Time Machine keeps one for each hour of a day")
        XCTAssertEqual(byId["filevault"]?.isOptimal, true)
        XCTAssertEqual(byId["ssd"]?.isOptimal, false, "a failing drive isn’t hidden behind FileVault")
        XCTAssertEqual(byId["ssd"]?.value, "Failing")
    }

    func testAnUnknownAnswerIsNotAFault() async {
        let report = await LiveSystemEngine.shared.runHealthDiagnostics(fullDiskAccess: true, swapMB: 0, probe: { _, _ in .timedOut }, onProgress: { _ in })
        XCTAssertEqual(HealthSummary(report.tiles).unknown, 4)
        XCTAssertFalse(HealthSummary(report.tiles).sentence.contains("needs"))
    }

    func testTheSummaryNamesTheNumbers() {
        func tile(_ id: String, _ value: String, _ ok: Bool) -> HealthDiagnosticTile {
            HealthDiagnosticTile(id: id, icon: "", title: id, value: value, detail: "", isOptimal: ok, actionLabel: nil)
        }
        XCTAssertEqual(HealthSummary([tile("a", "On", true), tile("b", "On", true)]).sentence, "Everything checked is fine")
        XCTAssertEqual(HealthSummary([tile("a", "On", true), tile("b", "Off", false)]).sentence, "1 of 2 needs a look")
        XCTAssertEqual(HealthSummary([tile("a", "On", true), tile("b", "Timed out", false)]).sentence, "1 is fine, 1 couldn’t be checked")
    }
}
