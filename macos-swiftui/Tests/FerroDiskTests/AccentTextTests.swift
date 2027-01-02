import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroDisk

/// Small words use the theme's accent text color. In dark Ferro the plain accent is too dark to read at that size.
@MainActor
final class AccentTextTests: XCTestCase {
    func testAccentTextIsReadableInEveryBuiltInTheme() throws {
        for id in FerroThemeResolver.builtInIDs {
            for mode in [FerroThemePreferences.Mode.dark, .light, .highContrast] {
                let snapshot = try FerroThemeResolver.shared.resolve(
                    preferences: .init(theme: id, mode: mode), system: .init(isDark: mode == .dark)
                )
                let style = UiThemeStyle(from: snapshot)
                XCTAssertEqual(style.accentText, Color(ferroHex: snapshot.accentText), "\(id) \(mode)")
                for (name, background) in [
                    ("canvas", style.canvas), ("surface", style.surface), ("raised", style.elevated),
                ] {
                    XCTAssertGreaterThanOrEqual(
                        contrast(style.accentText, background), 4.5, "accent text on \(name) in \(id) \(mode)"
                    )
                }
            }
        }
    }

    func testDarkFerroUsesCoralForWordsAndKeepsItsRedAccent() throws {
        let style = UiThemeStyle(from: try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ferro", mode: .dark), system: .init(isDark: true)
        ))
        XCTAssertEqual(style.accentText, Color(ferroHex: "#ff978b"))
        XCTAssertEqual(style.accent, Color(ferroHex: "#dc2626"))
    }

    func testWithoutAThemeWordsUseTheSystemLinkColor() {
        XCTAssertEqual(UiThemeStyle().accentText, Color(nsColor: .linkColor))
    }

    func testNoSmallTextUsesThePlainAccent() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/FerroDisk")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            for line in Self.smallAccentText(in: try String(contentsOf: file, encoding: .utf8)) {
                XCTFail("\(file.lastPathComponent):\(line) draws small text in the plain accent. Use theme.accentText.")
            }
        }
    }

    func testTheCheckTellsSmallTextFromIconsMarksAndLargeNumbers() {
        let small = [
            #"Text("Rescan").foregroundStyle(theme.accent)"#,
            "Text(\n  label\n)\n.font(theme.monoFont(11))\n.foregroundStyle(busy ? theme.textMuted : theme.accent)",
            #"Label("Open", systemImage: "folder").foregroundStyle(theme.accent.opacity(0.9))"#,
            #"Text(label).foregroundStyle(theme.tint(tone))"#,
            "attr[range].foregroundColor = theme.accent",
        ]
        for source in small { XCTAssertEqual(Self.smallAccentText(in: source).count, 1, source) }
        let allowed = [
            #"Text("Rescan").foregroundStyle(theme.accentText)"#,
            #"Text("Go").foregroundStyle(theme.accentFg).background(theme.accent)"#,
            "Text(name)\nImage(systemName: icon)\n.foregroundStyle(theme.accent)",
            #"Text("◆").foregroundStyle(theme.accent)"#,
            "Text(size).font(theme.numericFont(16, weight: .bold)).foregroundStyle(theme.accent)",
            #"Text("DISK").foregroundStyle(theme.accent)"#,
        ]
        for source in allowed { XCTAssertEqual(Self.smallAccentText(in: source), [], source) }
    }

    /// Line numbers where a word takes the plain accent. It does not follow a color that a helper function returns.
    private static func smallAccentText(in source: String) -> [Int] {
        let usesAccent = #/foreground(?:Style|Color)(?:(?!\)\.)[^\n])*?theme\.(?:accent(?![A-Za-z])|tint\()/#
        let view = #/(?:^|[^A-Za-z])(?<kind>Text|Label|Link|Button|Image)\(/#
        let mark = #/^Text\("[^"A-Za-z0-9]+"\)/#
        let largeNumber = #/numericFont\((?:1[4-9]|[2-9][0-9])(?:\.[0-9]+)?, weight: \.bold\)/#
        return source.matches(of: usesAccent).compactMap { match in
            let before = source[..<match.range.lowerBound]
            let line = before.count { $0 == "\n" } + 1
            if match.output.hasPrefix("foregroundColor =") { return line }
            guard let owner = before.matches(of: view).last, owner.output.kind != "Image" else { return nil }
            let text = before[owner.output.kind.startIndex...]
            // The red half of the wordmark keeps the accent.
            if text.hasPrefix(#"Text("DISK")"#) || text.contains(mark) || text.contains(largeNumber) { return nil }
            return line
        }
    }

    private func contrast(_ first: Color, _ second: Color) -> Double {
        func luminance(_ color: Color) -> Double {
            let parts = color.resolve(in: EnvironmentValues())
            return 0.2126 * Double(parts.linearRed) + 0.7152 * Double(parts.linearGreen) + 0.0722 * Double(parts.linearBlue)
        }
        let levels = [luminance(first), luminance(second)].sorted()
        return (levels[1] + 0.05) / (levels[0] + 0.05)
    }
}
