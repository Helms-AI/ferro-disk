import AppKit
import SwiftUI
import XCTest
@testable import FerroDisk

final class FerroDiskHeaderTests: XCTestCase {
    @MainActor
    func testWindowButtonsAndHeaderHitTargetsStayAlignedAfterResizeAndThemeChange() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let header = FerroDiskHeader(
            activePillar: "storage", volumeName: "Macintosh HD",
            freeSpace: "187 GB", scanSummary: nil, navigate: { _ in }
        )
        let host = NSHostingView(rootView: header.frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea())
        host.sizingOptions = []
        window.contentView = host

        for width in [1220, 1080, 1680] {
            window.setContentSize(NSSize(width: width, height: 680))
            window.appearance = NSAppearance(named: width == 1080 ? .aqua : .darkAqua)
            window.layoutIfNeeded()
            let frameView = try XCTUnwrap(host.superview)
            for x in [window.frame.width / 2, window.frame.width - 28] {
                let point = NSPoint(x: x, y: window.frame.height - 25)
                let hit = try XCTUnwrap(frameView.hitTest(point))
                XCTAssertTrue(hit === host || hit.isDescendant(of: host), "Header controls must receive clicks through the title bar, hit \(hit)")
            }
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let button = try XCTUnwrap(window.standardWindowButton(type))
                let frame = button.convert(button.bounds, to: nil)
                XCTAssertEqual(window.frame.height - frame.midY, 25, accuracy: 0.5)
                XCTAssertLessThan(frame.maxX, 80, "Window buttons must clear the app icon")
            }
        }
    }
}
