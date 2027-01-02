import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroDisk

/// A theme may have a style file beside it. FerroDisk draws with each value that the file sets, and with nothing else.
@MainActor
final class ThemeStyleFileTests: XCTestCase {
    private let plain = #""radius_sm":4,"dur_fast_ms":100,"dur_med_ms":200"#

    private func look(
        _ values: String?, mode: FerroThemePreferences.Mode = .dark, motion: FerroThemePreferences.Motion = .full, id: String = "sample"
    ) throws -> UiThemeStyle {
        let snapshot = try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.sample", mode: mode, motion: motion), source: StyleFixture.theme(plain, mode: mode),
            style: values.map { StyleFixture.style($0, mode: mode, id: id) }, system: .init(isDark: true)
        )
        if values != nil, id == "sample" {
            XCTAssertEqual(snapshot.style?.status, .applied, snapshot.style?.reason ?? "no style")
        }
        return UiThemeStyle(from: snapshot)
    }

    func testBuiltInThemesKeepTheirLook() {
        for theme in DiskAppearance.presets {
            XCTAssertEqual(theme.chosen, ThemeStyleValues(), theme.id)
            XCTAssertEqual([theme.textSize(11), theme.textSize(12.5), theme.codeSize(10), theme.codeSize(12), theme.headingSize(16)], [11, 12.5, 10, 12, 16])
            XCTAssertEqual(theme.headingFont(16), theme.displayFont(16, weight: .bold))
            XCTAssertEqual([theme.radiusMd, theme.radiusLg], [theme.radiusSm * 2, theme.radiusSm * 3])
            XCTAssertEqual(theme.borderWidth, theme.isHighContrast ? 1.5 : 1)
            XCTAssertEqual(theme.hairline, 1)
            XCTAssertEqual(theme.stateBorder(1.3), 1.3)
            XCTAssertEqual(theme.lineSpacing(3), 3)
            XCTAssertEqual(theme.bodyLineSpacing, 0)
            XCTAssertEqual(theme.controlHeight(50), 50)
            XCTAssertEqual(theme.textWidth(78), 78)
            XCTAssertEqual(theme.pressScale, 1)
            XCTAssertEqual(theme.disabledOpacity(0.55), 0.55)
            XCTAssertEqual(theme.link, theme.accentText)
            XCTAssertEqual(theme.backdrop, theme.canvas)
            XCTAssertFalse(theme.enlargesText)
            XCTAssertNil(theme.chartLevels)
            XCTAssertEqual(theme.iconFont(11.5, weight: .medium), .system(size: 11.5, weight: .medium))
            XCTAssertEqual(theme.iconFont(inline: 11), theme.bodyFont(11))
            for state in [ControlState.normal, .hovered, .pressed, .selected] { XCTAssertEqual(theme.drawn(state), theme) }
            XCTAssertEqual(theme.overlay, theme)
        }
    }

    func testAValueThatTheFileLeavesOutKeepsItsLook() throws {
        let without = try look(nil), onlyLink = try look(##""link":"#8ab4ff""##)
        XCTAssertEqual(onlyLink.link, Color(ferroHex: "#8ab4ff"))
        XCTAssertEqual(onlyLink.accentText, without.accentText)
        XCTAssertEqual(onlyLink.borderWidth, without.borderWidth)
        XCTAssertEqual(onlyLink.bodyFont(13), without.bodyFont(13))
        XCTAssertEqual(onlyLink.drawn(.selected), onlyLink)
        XCTAssertEqual(onlyLink.fastAnimation, without.fastAnimation)
    }

    func testTextSizesWeightsAndLineHeights() throws {
        let style = try look(#""body_size_px":15,"caption_size_px":13,"code_size_px":14,"label_weight":700,"body_line_height_percent":170"#)
        XCTAssertEqual(style.textSize(13), 15)
        XCTAssertEqual(style.textSize(11), 13)
        XCTAssertLessThanOrEqual(style.textSize(11.9), style.textSize(12), "A caption is never larger than body text")
        XCTAssertEqual(style.codeSize(12), 14)
        XCTAssertEqual(style.bodyFont(13, weight: .medium), style.bodyFont(13, weight: .bold))
        XCTAssertEqual(style.bodyFont(13, weight: .semibold), style.bodyFont(13, weight: .bold), "A selected label is never lighter")
        XCTAssertEqual(style.bodyLineSpacing, 7.5, accuracy: 0.001)
        XCTAssertEqual(style.lineSpacing(3), style.bodyLineSpacing)
        XCTAssertGreaterThan(style.controlHeight(50), 50)
        XCTAssertGreaterThan(style.textWidth(78), 78)
        XCTAssertEqual(try look(#""body_size_px":12"#).controlHeight(50), 50, "Smaller text does not shrink a row")
    }

    func testHeadings() throws {
        let style = try look(#""heading_size_px":24,"heading_weight":800,"heading_tracking":"tight","heading_line_height_percent":140"#)
        XCTAssertEqual(style.headingSize(20), 24)
        XCTAssertEqual(style.headingTracking(20), -0.48, accuracy: 0.001)
        XCTAssertEqual(style.headingLineSpacing(20), 4.8, accuracy: 0.001)
        XCTAssertEqual(style.headingFont(20), style.displayFont(24, weight: .heavy))
        XCTAssertEqual(try look(#""heading_size_px":16"#).headingSize(13), 13, "A heading stays at least as large as body text")
    }

    func testCornersBordersShadowsAndIcons() throws {
        let style = try look(##""radius_md":18,"radius_lg":26,"border_width_px":2,"icon_stroke_percent":175,"shadow_color":"#102030","shadow_strength":50"##)
        XCTAssertEqual([style.radiusSm, style.radiusMd, style.radiusLg], [4, 18, 26])
        XCTAssertEqual([style.borderWidth, style.hairline, style.stateBorder(1.5)], [2, 2, 2])
        XCTAssertEqual(style.iconFont(12, weight: .regular), .system(size: 12, weight: .semibold))
        XCTAssertEqual(style.shadow(.floating).color, Color(ferroHex: "#102030").opacity(0.5))
        let flat = try look(#""border_width_px":0,"shadow_strength":0"#)
        XCTAssertEqual(flat.borderWidth, 0)
        XCTAssertEqual(flat.fieldBorder, 1, "A text box needs an edge")
        XCTAssertEqual(flat.stateBorder(1), 1, "A selected item needs an edge")
        for level in ThemeShadow.Level.allCases { XCTAssertEqual(flat.shadow(level).color, .clear) }
        XCTAssertEqual(flat.glow(flat.accent), .clear)
    }

    func testSelectedRowsUseTheirOwnColorsAndStayReadable() throws {
        // The same amber as the accent, so an accent mark would vanish on it.
        let style = try look(##""selected_bg":"#ffb000","selected_fg":"#1a1000""##)
        let row = style.drawn(.selected)
        XCTAssertEqual(row.rowFill(.clear), Color(ferroHex: "#ffb000"))
        XCTAssertEqual(row.textPrimary, Color(ferroHex: "#1a1000"))
        for color in [row.textPrimary, row.textSecondary, row.textMuted, row.accentText, row.link, row.success, row.warning, row.danger] {
            XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(color, Color(ferroHex: "#ffb000")), 4.5)
        }
        XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(row.accent, Color(ferroHex: "#ffb000")), 3)
        XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(row.accentFg, row.accent), 4.5)
        for index in 0..<8 { XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(row.chartSeries(index), Color(ferroHex: "#ffb000")), 1.5) }
        XCTAssertEqual(row.soft(.success), Color(ferroHex: "#ffb000"), "A tag on the row keeps readable words")
        XCTAssertEqual(row.drawn(.normal).rowFill(.clear), .clear, "A control inside a row does not repeat its fill")
    }

    func testHoverAndPressedColors() throws {
        let style = try look(##""hover_bg":"#26364a","pressed_bg":"#304560""##)
        XCTAssertEqual(style.drawn(.hovered).rowFill(.clear), Color(ferroHex: "#26364a"))
        XCTAssertEqual(style.drawn(.pressed).rowFill(.clear), Color(ferroHex: "#304560"))
        XCTAssertEqual(style.drawn(.selected), style)
        for state in [ControlState.hovered, .pressed] {
            let drawn = style.drawn(state)
            for color in [drawn.textPrimary, drawn.textSecondary, drawn.textMuted] {
                XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(color, drawn.rowFill(.clear)), 4.5)
            }
        }
    }

    func testMenusAndSheetsUseTheOverlayColors() throws {
        let style = try look(##""overlay_bg":"#182436","overlay_border":"#5a6f8c""##)
        let overlay = style.overlay
        XCTAssertEqual(overlay.surface, Color(ferroHex: "#182436"))
        XCTAssertEqual(overlay.backdrop, Color(ferroHex: "#182436"))
        XCTAssertEqual(overlay.borderStrong, Color(ferroHex: "#5a6f8c"))
        XCTAssertEqual(overlay.canvas, style.canvas, "Boxes inside a sheet keep their own fill")
        XCTAssertGreaterThanOrEqual(ThemeContrast.ratio(overlay.textMuted, overlay.surface), 4.5)
        XCTAssertEqual(style.backdrop, style.canvas, "The window itself is not an overlay")
    }

    func testDisabledControlsPressAndMotion() throws {
        let values = #""disabled_opacity_percent":50,"press_scale_percent":96,"motion_easing":"cubic-bezier(0.34, 1.45, 0.64, 1)""#
        let style = try look(values)
        XCTAssertEqual(style.disabledOpacity(0.55), 0.5)
        XCTAssertEqual(style.pressScale, 0.96)
        XCTAssertEqual(style.fastAnimation, .timingCurve(0.34, 1.45, 0.64, 1, duration: 0.1))
        XCTAssertEqual(style.mediumAnimation, .timingCurve(0.34, 1.45, 0.64, 1, duration: 0.2))
        let still = try look(values, motion: .reduced)
        XCTAssertNil(still.fastAnimation)
        XCTAssertNil(still.mediumAnimation)
        XCTAssertEqual(still.pressScale, 1, "Reduced motion wins")
    }

    func testOnlySoundTimingFunctionsAreUsed() {
        XCTAssertEqual(MotionCurve(css: "cubic-bezier(0.2, 0, 0, 1)"), MotionCurve(x1: 0.2, y1: 0, x2: 0, y2: 1))
        XCTAssertEqual(MotionCurve(css: "ease-in-out"), MotionCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1))
        for css in ["", "steps(4)", "cubic-bezier(1, 2)", "cubic-bezier(2, 0, 0, 1)", "cubic-bezier(a, 0, 0, 1)", "cubic-bezier(0, nan, 0, 1)"] {
            XCTAssertNil(MotionCurve(css: css), css)
        }
    }

    func testChartLevelsFollowTheFile() throws {
        let style = try look(##""chart_sequential_1":"#223344","chart_sequential_5":"#aaccee""##)
        XCTAssertEqual(style.chartLevels?.count, 5)
        XCTAssertEqual(style.chartLevels?.first, Color(ferroHex: "#223344"))
        XCTAssertEqual(style.chartLevels?.last, Color(ferroHex: "#aaccee"))
    }

    func testSidePanelsGrowWithLargerTextUpToALimit() throws {
        XCTAssertEqual(try look(#""heading_weight":700"#).sidePanelWidth(340), 340)
        let larger = try look(#""body_size_px":18,"code_size_px":18"#)
        XCTAssertTrue(larger.enlargesText)
        XCTAssertGreaterThan(larger.sidePanelWidth(340), 340)
        XCTAssertLessThanOrEqual(larger.sidePanelWidth(340), 408)
    }

    /// Orchid's heavier labels cut "100 MB or more" short in a menu of the usual width.
    func testMenusHaveRoomForHeavierLabels() throws {
        let label = "100 MB or more"
        func width(_ weight: NSFont.Weight) -> CGFloat {
            (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: weight)]).width
        }
        for (value, weight) in [(600, NSFont.Weight.semibold), (700, .bold), (800, .heavy)] {
            let style = try look(#""label_weight":\#(value)"#)
            XCTAssertGreaterThanOrEqual(style.menuWidth(144) - 144, width(weight) - width(.medium))
            XCTAssertTrue(style.changesText)
        }
        for style in DiskAppearance.presets {
            XCTAssertEqual(style.menuWidth(144), 144)
            XCTAssertFalse(style.changesText)
        }
    }

    func testVeryRoundCornersStayInsideALowShape() {
        let low = CGRect(x: 0, y: 0, width: 200, height: 28)
        XCTAssertEqual(ThemeCorners(48).path(in: low), RoundedRectangle(cornerRadius: 48, style: .circular).path(in: low))
        XCTAssertEqual(ThemeCorners(4).path(in: low), RoundedRectangle(cornerRadius: 4, style: .continuous).path(in: low))
    }

    func testSearchAndPromptBoxesKeepAGrayOutline() throws {
        for style in DiskAppearance.presets + [try look(#""focus_ring_width_px":3,"border_width_px":4"#)] {
            XCTAssertEqual(style.outline(of: .search, isFocused: true, usual: style.panelBorder).color, style.textMuted)
            XCTAssertEqual(style.outline(of: .field, isFocused: true, usual: style.panelBorder).color, style.focusRing)
            XCTAssertEqual(style.outline(of: .search, isFocused: false, usual: style.panelBorder).color, style.panelBorder)
            XCTAssertEqual(style.outline(of: .field, isFocused: true, usual: style.panelBorder).width, style.chosen.focusRingWidth ?? 2)
            for isFocused in [true, false] {
                XCTAssertEqual(style.outline(of: .search, isFocused: isFocused, usual: style.panelBorder).width, style.isHighContrast ? 1.5 : 1)
            }
        }
        // Every box for a search or a prompt must ask for the gray outline.
        let markers = ["TextField(\"Search", "TextField(\"Ask about", "text: $promptText", "(text: $goal"]
        var found = 0
        for (name, text) in try sources() {
            for marker in markers {
                for part in text.components(separatedBy: marker).dropFirst() {
                    found += 1
                    let isPanel = text.contains("SurfacePanel(elevated: true, promptFocus: isPromptFocused") && marker.contains("Ask about")
                    let chrome = part.components(separatedBy: ".inputChrome(").dropFirst().first
                    XCTAssertTrue(isPanel || chrome?.hasPrefix(".search") == true, "\(name): \(marker) needs the gray outline")
                }
            }
        }
        XCTAssertEqual(found, 8)
    }

    func testAMarkIsLeftOutWhereTheSelectedColorStandsOut() throws {
        let solid = try look(##""selected_bg":"#ffb000","selected_fg":"#1a1000""##)
        XCTAssertEqual(solid.drawn(.selected).selectionMark, .clear)
        let quiet = try look(##""selected_bg":"#26364a","selected_fg":"#ffffff""##).drawn(.selected)
        XCTAssertEqual(quiet.selectionMark, quiet.accent)
        for style in DiskAppearance.presets { XCTAssertEqual(style.drawn(.selected).selectionMark, style.accent) }
    }

    func testViewsTakeEverySizeAndColorFromTheTheme() throws {
        for (name, text) in try sources() where !["DesignSystem.swift", "ThemeStyleValues.swift"].contains(name) {
            for banned in [".font(.system(", "Color.black", "Color.white", "Color(red", "Color(hex", "lineWidth: 1)", "lineWidth: theme.isHighContrast", ".lineSpacing(2)", ".lineSpacing(3)", "easeOut(", ".shadow(radius"] {
                XCTAssertFalse(text.replacingOccurrences(of: "theme.lineSpacing", with: "").contains(banned), "\(name) has \(banned). Ask the theme for it.")
            }
        }
    }

    private func sources() throws -> [(String, String)] {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/FerroDisk")
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    // MARK: - Files on disk

    func testABadStyleFileLeavesTheThemeAloneAndSaysWhy() throws {
        let home = try StyleHome()
        defer { home.remove() }
        let plainLook = home.appearance()
        XCTAssertNil(plainLook.styleProblem)
        let cases: [(String, Data)] = [
            ("another theme", StyleFixture.style(#""body_size_px":15"#, id: "other")),
            ("can’t be used", Data("{".utf8)),
            ("can’t be used", StyleFixture.style(#""body_size_px":900"#)),
            ("hard to read", StyleFixture.style(##""selected_bg":"#777777","selected_fg":"#787878""##)),
        ]
        for (words, file) in cases {
            try file.write(to: home.style, options: .atomic)
            let appearance = home.appearance()
            XCTAssertEqual(appearance.current, plainLook.current)
            XCTAssertNil(appearance.lastError, "The theme itself is fine")
            XCTAssertTrue(appearance.styleProblem?.contains(words) == true, "\(appearance.styleProblem ?? "no words") should say: \(words)")
        }
    }

    func testAddingChangingAndRemovingTheFileUpdatesTheRunningApp() async throws {
        let home = try StyleHome()
        defer { home.remove() }
        let appearance = home.appearance()
        let model = FerroAppModel(startServices: false, appearance: appearance)
        let usual = model.theme
        try StyleFixture.style(#""body_size_px":15"#).write(to: home.style, options: .atomic)
        try await waitFor { model.theme.textSize(13) == 15 }
        try StyleFixture.style(#""body_size_px":17"#).write(to: home.style, options: .atomic)
        try await waitFor { model.theme.textSize(13) == 17 }
        try Data("{".utf8).write(to: home.style, options: .atomic)
        try await waitFor { appearance.styleProblem != nil }
        XCTAssertEqual(model.theme, usual)
        try FileManager.default.removeItem(at: home.style)
        try await waitFor { appearance.styleProblem == nil }
        XCTAssertEqual(model.theme, usual)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition())
    }
}

private enum StyleFixture {
    static func theme(_ tokens: String, mode: FerroThemePreferences.Mode = .dark) -> Data {
        Data("""
        {"schema_version":1,"contract_id":"@ferro/theme-schema@1","id":"sample","name":"Sample","version":"1.0.0",
         "variants":[{"mode":"\(mode.rawValue)","base":"ferro","tokens":{\(tokens)}}]}
        """.utf8)
    }

    static func style(_ tokens: String, mode: FerroThemePreferences.Mode = .dark, id: String = "sample") -> Data {
        Data("""
        {"schema_version":1,"contract_id":"@ferro/theme-style@1","id":"\(id)","version":"1.0.0",
         "variants":[{"mode":"\(mode.rawValue)","tokens":{\(tokens)}}]}
        """.utf8)
    }
}

/// A theme folder of its own, so a test never reads or changes the person's themes.
@MainActor
private struct StyleHome {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ThemeStyleFileTests.\(UUID().uuidString)"
    var style: URL { home.appending(path: "themes/ada.sample.ferro-style.json") }

    init() throws {
        try FileManager.default.createDirectory(at: home.appending(path: "themes"), withIntermediateDirectories: true)
        try StyleFixture.theme(#""radius_sm":4"#).write(to: home.appending(path: "themes/ada.sample.ferro-theme.json"))
        try Data(#"{"schema_version":1,"theme":"ada.sample","mode":"dark","density":"compact","motion":"full","revision":1}"#.utf8)
            .write(to: home.appending(path: "appearance.json"))
    }

    func appearance() -> DiskAppearance { DiskAppearance(defaults: UserDefaults(suiteName: suite)!, home: home) }

    func remove() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }
}
