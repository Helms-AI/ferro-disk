@testable import FerroDiskIdentity
import XCTest

final class AppFoldersTests: XCTestCase {
    private let normal = AppFolders(dataFolder: "FerroDisk", command: "ferro-disk", bundleID: "ai.helms.ferrodisk", isPreview: false)
    private let preview = AppFolders(
        dataFolder: "ai.helms.ferrodisk.preview.scan", command: "scan-preview", bundleID: "ai.helms.ferrodisk.preview.scan", isPreview: true)

    // Changing these would hide the data and services people already have.
    func testTheNormalAppKeepsItsPlaces() {
        XCTAssertEqual(normal.support(home: "/h").path, "/h/Library/Application Support/FerroDisk")
        XCTAssertEqual(normal.settings(home: "/h").path, "/h/.config/ferrodisk")
        XCTAssertEqual(normal.service("indexer"), "ai.helms.ferrodisk.indexer.plist")
        XCTAssertEqual(normal.service("sentinel"), "ai.helms.ferrodisk.sentinel.plist")
    }

    func testAPreviewSharesNothingWithTheNormalApp() {
        XCTAssertEqual(preview.support(home: "/h").path, "/h/Library/Application Support/ai.helms.ferrodisk.preview.scan")
        XCTAssertEqual(preview.settings(home: "/h").path, "/h/.config/scan-preview")
        XCTAssertEqual(preview.service("sentinel"), "ai.helms.ferrodisk.preview.scan.sentinel.plist")
    }

    func testALongFolderStillGetsAUsableSocket() {
        let short = URL(fileURLWithPath: "/h/FerroDisk")
        XCTAssertEqual(AppFolders.socket("indexer.sock", in: short).path, "/h/FerroDisk/indexer.sock")
        let long = URL(fileURLWithPath: "/h/" + String(repeating: "a", count: 110))
        let socket = AppFolders.socket("indexer.sock", in: long)
        XCTAssertLessThan(socket.path.utf8.count, 104)
        XCTAssertEqual(socket, AppFolders.socket("indexer.sock", in: long))
        XCTAssertNotEqual(socket, AppFolders.socket("sentinel.sock", in: long))
    }

    func testTheBuildUsesItsOwnIdentity() {
        XCTAssertEqual(AppFolders.current.support(home: "/h").lastPathComponent, BuildIdentity.dataFolder)
        XCTAssertEqual(AppFolders.current.isPreview, BuildIdentity.isPreview)
    }
}
