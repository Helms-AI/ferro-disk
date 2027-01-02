import Foundation
import FerroDiskScanner
import XCTest
@testable import FerroDisk

final class FilesAndAppsWordingTests: XCTestCase {
    private func app(_ name: String, bytes: Int64 = 100, lastUsed: Date? = nil) -> InstalledAppRecord {
        InstalledAppRecord(id: name, name: name, path: "/Applications/\(name).app", bundleId: "example.\(name)", totalBytes: bytes, footprints: [], lastUsed: lastUsed)
    }

    func testAnAppWithoutARecordOfUseIsNotCalledUnused() {
        let unknown = app("Draw")
        XCTAssertFalse(unknown.isUnused90Days)
        XCTAssertEqual(unknown.lastUsedSentence, "macOS has no record of its last use.")
        let old = app("Paint", lastUsed: Date().addingTimeInterval(-120 * 86_400))
        XCTAssertTrue(old.isUnused90Days)
        XCTAssertTrue(old.lastUsedSentence.hasPrefix("Last used "))
    }

    func testTheAppsHeadlineSaysWhatTheListHolds() {
        let old = Date().addingTimeInterval(-120 * 86_400)
        let apps = [app("A", lastUsed: old), app("B", lastUsed: Date()), app("C")]
        XCTAssertEqual(AppsHeadline(apps: apps, sort: "largest", size: "300 bytes").text, "3 apps, 300 bytes")
        XCTAssertEqual(AppsHeadline(apps: [apps[0]], sort: "largest", size: "100 bytes").text, "1 app, 100 bytes")
        XCTAssertEqual(AppsHeadline(apps: [apps[0]], sort: "unused90", size: "100 bytes").text, "1 app not used for 90 days, 100 bytes")
    }

    func testARunningAppMustQuitBeforeItGoesToTheTrash() {
        let draw = app("Draw")
        let running = [URL(fileURLWithPath: "/Applications/Draw.app")]
        XCTAssertTrue(draw.isRunning(among: running))
        XCTAssertFalse(app("Paint").isRunning(among: running))
    }

    func testDuplicateWordsCountCopiesCorrectly() {
        XCTAssertEqual(DuplicateWording.moveTitle(copies: 1, preview: false), "Move 1 copy to Trash")
        XCTAssertEqual(DuplicateWording.moveTitle(copies: 3, preview: false), "Move 3 copies to Trash")
        XCTAssertEqual(DuplicateWording.moveTitle(copies: 1, preview: true), "Preview moving 1 copy")
        XCTAssertEqual(DuplicateWording.headline(groups: 1, size: "5 MB"), "1 file has copies. They take 5 MB extra.")
        XCTAssertEqual(DuplicateWording.headline(groups: 6, size: "60 MB"), "6 files have copies. They take 60 MB extra.")
    }

    func testThePathInTheDiskMapStartsAtTheHomeFolder() {
        let home = "/Users/sam"
        XCTAssertEqual(FolderTrail(path: "/Users/sam/Movies/Lake", home: home).steps.map(\.label), ["Home", "Movies", "Lake"])
        XCTAssertEqual(FolderTrail(path: "/Users/sam", home: home).steps.map(\.path), ["/Users/sam"])
        XCTAssertEqual(FolderTrail(path: "/Library/Caches", home: home).steps.map(\.label), ["/", "Library", "Caches"])
        XCTAssertEqual(FolderTrail(path: "/Users/samantha", home: home).steps.map(\.path), ["/", "/Users", "/Users/samantha"])
        XCTAssertEqual(FolderTrail(path: "/", home: home).steps.map(\.label), ["/"])
    }

    func testTheFirstArrowKeyChoosesTheFirstRow() {
        let rows = ["a", "b", "c"]
        XCTAssertEqual(ListStep.next(in: rows, from: nil, by: 1), "a")
        XCTAssertEqual(ListStep.next(in: rows, from: nil, by: -1), "a")
        XCTAssertEqual(ListStep.next(in: rows, from: "gone", by: 1), "a")
        XCTAssertEqual(ListStep.next(in: rows, from: "a", by: 1), "b")
        XCTAssertEqual(ListStep.next(in: rows, from: "c", by: 1), "c")
        XCTAssertNil(ListStep.next(in: [], from: "a", by: 1))
    }

    func testNothingIsChosenInAListUntilSomeoneChooses() {
        XCTAssertNil(ListStep.chosen(nil, in: ["a", "b"], id: \.self))
        XCTAssertNil(ListStep.chosen("gone", in: ["a", "b"], id: \.self))
        XCTAssertEqual(ListStep.chosen("b", in: ["a", "b"], id: \.self), "b")
    }

    @MainActor
    func testADuplicateScanChoosesNoFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let scan = folder.appendingPathComponent("scan")
        try FileManager.default.createDirectory(at: scan, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["first", "second"] { try Data(repeating: 0x4B, count: 230_000).write(to: scan.appendingPathComponent(name)) }
        let model = FerroAppModel(screenCache: ScreenStateCacheStore(directoryURL: folder), startServices: false)
        model.startDuplicateScan(root: scan.path)
        for _ in 0..<200 where !model.hasCurrentDuplicateResult { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.duplicateClusters.count, 1)
        XCTAssertNil(model.selectedDuplicateClusterId)
    }

    @MainActor
    func testTheToolCountMatchesTheToolServer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FerroDiskMcp")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        func count(_ text: String) throws -> Int {
            try files.reduce(0) { $0 + (try String(contentsOf: $1, encoding: .utf8)).components(separatedBy: text).count - 1 }
        }
        let model = FerroAppModel(startServices: false)
        XCTAssertEqual(model.mcpDetectiveToolCount, try count("\"name\": \"ferro_") + count("static let name = \"ferro_"))
        XCTAssertEqual(model.mcpPlaybookCount, try count(" name: \"ferro_"))
    }
}
