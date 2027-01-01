import AppKit
import SwiftUI
import XCTest
@testable import FerroDisk

/// Every control must react anywhere inside its visible shape, not only where
/// something is drawn.
final class ClickAreaTests: XCTestCase {
    @MainActor
    private func makeWindow(_ view: some View, size: NSSize) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        pump()
        return window
    }

    @MainActor
    private func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    @MainActor
    private func click(_ window: NSWindow, _ x: CGFloat, _ y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
            pump()
        }
    }

    @MainActor
    func testButtonsReactAcrossTheirWholeArea() throws {
        var clicks = 0
        let button = Button { clicks += 1 } label: { Text("i").frame(width: 200, height: 60) }.buttonStyle(.wholeArea)
        let window = makeWindow(button, size: NSSize(width: 200, height: 60))
        defer { window.close() }
        for (x, y) in [(100, 30), (3, 3), (197, 3), (3, 57), (197, 57)] as [(CGFloat, CGFloat)] { try click(window, x, y) }
        XCTAssertEqual(clicks, 5)
    }

    @MainActor
    func testClickingATextBoxEdgeStartsTyping() throws {
        let box = HStack { Image(systemName: "magnifyingglass").allowsHitTesting(false); TextField("Search…", text: .constant("")).textFieldStyle(.plain) }
            .padding(20)
            .clickToType()
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white))
        let window = makeWindow(box, size: NSSize(width: 300, height: 70))
        defer { window.close() }
        // The padding, then the search icon.
        for (x, y) in [(4, 11), (296, 60), (28, 35)] as [(CGFloat, CGFloat)] {
            window.makeFirstResponder(nil)
            XCTAssertFalse(window.firstResponder is NSTextView)
            try click(window, x, y)
            XCTAssertTrue(window.firstResponder is NSTextView, "Clicked at \(x), \(y)")
        }
    }

    func testEveryTextBoxStartsTypingFromItsEdges() throws {
        for (name, text) in try sourceFiles() where name != "ClickArea.swift" {
            let fields = text.components(separatedBy: "TextField(").count - 1
            XCTAssertEqual(text.components(separatedBy: ".clickToType()").count - 1, fields, name)
        }
    }

    /// `.plain` ignores clicks on empty parts of a control.
    func testNoControlUsesThePlainButtonStyle() throws {
        for (name, text) in try sourceFiles() {
            XCTAssertFalse(text.contains("buttonStyle(.plain)"), "Use .buttonStyle(.wholeArea) in \(name)")
        }
    }

    private func sourceFiles() throws -> [(name: String, text: String)] {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/FerroDisk")
        return try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    private struct SheetHost: View {
        let onClick: (String) -> Void
        @State private var isShown = false
        var body: some View {
            VStack(spacing: 0) {
                FerroDiskHeader(activePillar: "storage", volumeName: "Disk", freeSpace: "1 GB", scanSummary: nil, navigate: { _ in })
                Spacer()
            }
            .ignoresSafeArea(.container, edges: .top)
            .sheet(isPresented: $isShown) {
                VStack {
                    Button { onClick("top") } label: { Text("Done").frame(width: 400, height: 40) }.buttonStyle(.wholeArea)
                    Spacer()
                    Button { onClick("bottom") } label: { Text("Save").frame(width: 400, height: 40) }.buttonStyle(.wholeArea)
                }
                .frame(width: 400, height: 300)
            }
            .onAppear { isShown = true }
        }
    }

    @MainActor
    func testSheetControlsReactToClicks() throws {
        var clicked: [String] = []
        let window = makeWindow(SheetHost { clicked.append($0) }, size: NSSize(width: 1100, height: 700))
        defer { window.close() }
        for _ in 0..<20 where window.attachedSheet == nil { pump() }
        let sheet = try XCTUnwrap(window.attachedSheet)
        for _ in 0..<10 { pump() }
        XCTAssertFalse(sheet.ignoresMouseEvents)
        try click(sheet, 200, sheet.frame.height - 20)
        try click(sheet, 200, 20)
        XCTAssertEqual(clicked, ["top", "bottom"])
    }
}
