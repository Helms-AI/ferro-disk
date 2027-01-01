import AppKit
import SwiftUI

/// Center the system window controls in the same row as the SwiftUI navigation.
struct WindowButtonAlignment: NSViewRepresentable {
    let headerHeight: CGFloat

    func makeNSView(context: Context) -> AlignmentView {
        AlignmentView(frame: .zero)
    }

    func updateNSView(_ view: AlignmentView, context: Context) {
        view.headerHeight = headerHeight
    }

    final class AlignmentView: NSView {
        private weak var titlebarContainer: NSView?

        var headerHeight: CGFloat = 0 {
            didSet {
                if headerHeight != oldValue { alignButtons() }
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            if let window {
                center.removeObserver(self, name: nil, object: window)
            }
            if let titlebarContainer {
                center.removeObserver(self, name: NSView.frameDidChangeNotification, object: titlebarContainer)
            }
            titlebarContainer = nil
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Switching appearances can reset the title bar without resizing the window.
            if let container = window.standardWindowButton(.closeButton)?.superview?.superview {
                titlebarContainer = container
                container.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(windowChanged(_:)), name: NSView.frameDidChangeNotification, object: container
                )
            }
            for event in [
                NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                NSWindow.didExitFullScreenNotification,
            ] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(windowChanged(_:)), name: event, object: window
                )
            }
            alignButtons()
        }

        @objc private func windowChanged(_ notification: Notification) {
            if notification.name == NSView.frameDidChangeNotification,
               titlebarContainer?.frame.height == headerHeight { return }
            alignButtons()
        }

        private func alignButtons() {
            // AppKit owns the full-screen title bar and its reveal animation.
            guard headerHeight > 0, let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let minimize = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let bar = close.superview, let container = bar.superview,
                  minimize.superview === bar, zoom.superview === bar,
                  let parent = container.superview else { return }

            let y = parent.isFlipped ? 0 : parent.bounds.height - headerHeight
            let frame = NSRect(x: 0, y: y, width: parent.bounds.width, height: headerHeight)
            if container.frame != frame { container.frame = frame }
            if bar.frame != container.bounds { bar.frame = container.bounds }

            for (button, x) in [(close, CGFloat(14)), (minimize, 34), (zoom, 54)] {
                let origin = NSPoint(x: x, y: round((headerHeight - button.frame.height) / 2))
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }
    }
}
