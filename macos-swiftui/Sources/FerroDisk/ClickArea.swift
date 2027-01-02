import AppKit
import SwiftUI

/// Draws a button like `.plain`, but reacts anywhere inside it. `.plain` only
/// reacts where something is drawn, so clicks between letters are lost.
struct WholeAreaButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        WholeAreaLabel(isPressed: configuration.isPressed, label: configuration.label)
    }
}

private struct WholeAreaLabel<Label: View>: View {
    @Environment(\.uiTheme) private var theme
    @Environment(\.controlPress) private var press
    let isPressed: Bool
    let label: Label

    var body: some View {
        Group {
            if theme.pressScale < 1 {
                surface
                    .scaleEffect(isPressed ? theme.pressScale : 1)
                    .animation(theme.fastAnimation, value: isPressed)
            } else {
                // No scale effect at all: even a factor of 1 moves some icons by half a point.
                surface.opacity(isPressed ? 0.7 : 1)
            }
        }
        .onChange(of: isPressed) { _, pressed in press?.wrappedValue = pressed }
    }

    private var surface: some View {
        label.environment(\.isControlPressed, isPressed).contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == WholeAreaButtonStyle {
    static var wholeArea: WholeAreaButtonStyle { WholeAreaButtonStyle() }
}

/// Marks where a text box is, so a click can reach the field inside it.
private struct TextBoxLocator: NSViewRepresentable {
    final class Box {
        weak var view: NSView?

        @MainActor
        func startTyping() {
            guard let view, let window = view.window, let root = window.contentView,
                  let field = Self.editableField(in: root, overlapping: view.convert(view.bounds, to: nil)) else { return }
            window.makeFirstResponder(field)
        }

        @MainActor
        private static func editableField(in view: NSView, overlapping area: NSRect) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable,
               field.convert(field.bounds, to: nil).intersects(area) { return field }
            for child in view.subviews {
                if let field = editableField(in: child, overlapping: area) { return field }
            }
            return nil
        }
    }

    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

private struct ClickToType: ViewModifier {
    @State private var box = TextBoxLocator.Box()

    func body(content: Content) -> some View {
        content
            .background {
                Button(action: box.startTyping) { Color.clear }
                    .buttonStyle(.wholeArea)
                    .focusable(false)
                    .accessibilityHidden(true)
            }
            .background(TextBoxLocator(box: box).allowsHitTesting(false))
    }
}

extension View {
    /// Starts typing when any part of a text box is clicked, such as its padding
    /// or search icon. Put it after the padding and before the fill, which
    /// would block it. Icons inside need `allowsHitTesting(false)`.
    func clickToType() -> some View { modifier(ClickToType()) }
}
