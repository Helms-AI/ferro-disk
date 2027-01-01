import AppKit
import SwiftUI
import XCTest
import FerroDiskScanner
@testable import FerroDisk

@MainActor
final class FilePageTests: XCTestCase {
    func testOpeningModelDoesNotInventAFullDisk() {
        let model = FerroAppModel(startServices: false)
        XCTAssertEqual(model.volume.totalBytes, 0, "Unknown capacity must not appear as a full 1 TB volume")
        XCTAssertFalse(model.isAnyScanRunning)
    }

    func testFilePagesRenderLargeFixturesWithoutBlockingTheMainThread() throws {
        _ = NSApplication.shared
        let model = FerroAppModel(startServices: false)
        let now = Date()
        model.largeFiles = (0..<1354).map { index in
            let path = "/Users/fixture/projects/\(index)/build/release/big.bin"
            return LargeFileItem(id: path, name: "big.bin", path: path, bytes: 180_000_000, kind: "file", modified: now)
        }
        let copies = (0..<1233).map { index in
            let path = "/Users/fixture/backups/\(index)/copy.bin"
            return DuplicateCopy(id: path, path: path, modified: now, bytes: 200_000)
        }
        model.duplicateClusters = [DuplicateCluster(id: "group", name: "copy.bin", eachBytes: 200_000, copies: copies)]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1683, height: 1082),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = FerroRootShell(model: model).environment(\.uiTheme, model.theme)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        for screen in ["files_large", "files_duplicates", "files_large"] {
            let duration = ContinuousClock().measure {
                model.activePillar = "files"
                model.activeScreen = screen
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            XCTAssertLessThan(duration, Duration.milliseconds(250), "\(screen) blocked layout for \(duration)")
        }
    }
}
