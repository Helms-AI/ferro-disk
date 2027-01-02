import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroDisk

@MainActor
final class ThemePresentationTests: XCTestCase {
    private func customSnapshot() throws -> FerroThemeSnapshot {
        let source = #"""
        {"schema_version":1,"contract_id":"@ferro/theme-schema@1","id":"midnight","name":"Midnight",
         "version":"1.0.0","variants":[{"mode":"high-contrast","base":"high-contrast","tokens":{
            "bg_canvas":"#102030","accent":"#ffdd44","accent_fg":"#000000",
            "font_display":"Georgia","font_sans":"Helvetica","font_mono":"Menlo",
            "radius_sm":0,"atom_button_radius_px":9,"atom_input_radius_px":7,"atom_badge_radius_px":3
        }}]}
        """#
        return try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.midnight", mode: .highContrast, motion: .reduced),
            source: Data(source.utf8), system: .init(isDark: false)
        )
    }

    func testResolvedStyleUsesModeAndTokensIndependentlyOfPortableID() throws {
        let style = UiThemeStyle(from: try customSnapshot())
        XCTAssertEqual(style.id, "ada.midnight")
        XCTAssertEqual(style.name, "Midnight")
        XCTAssertTrue(style.isDark)
        XCTAssertTrue(style.isHighContrast)
        XCTAssertEqual(style.panelBorder, style.borderStrong)
        XCTAssertEqual(style.canvas, Color(ferroHex: "#102030"))
        XCTAssertEqual(style.accent, Color(ferroHex: "#ffdd44"))
        XCTAssertEqual(style.radiusSm, 0)
        XCTAssertEqual(style.displayFamily, "Georgia")
        XCTAssertEqual(style.monoFamily, "Menlo")
        XCTAssertEqual(style.bodyFont(13), Font.custom("Helvetica", size: 13).weight(.regular))
    }

    func testControlMetricsAreIndependentAndZeroMotionIsPreserved() throws {
        let style = UiThemeStyle(from: try customSnapshot())
        XCTAssertEqual(style.buttonRadius, 9)
        XCTAssertEqual(style.inputRadius, 7)
        XCTAssertEqual(style.badgeRadius, 3)
        XCTAssertTrue(style.reducedMotion)
        XCTAssertEqual(style.fastDuration, 0)
        XCTAssertEqual(style.mediumDuration, 0)
    }

    func testPresetsUseAllSevenEnginePalettesEvenWhenSystemAppearanceDiffers() throws {
        let expected = ["ferro", "ferro-light", "obsidian", "paper", "cobalt", "cobalt-light", "high-contrast"]
        XCTAssertEqual(DiskAppearance.presets.map(\.id), expected)
        for style in DiskAppearance.presets {
            let mode: FerroThemePreferences.Mode = switch style.id {
            case "paper", "ferro-light", "cobalt-light": .light
            case "high-contrast": .highContrast
            default: .dark
            }
            let snapshot = try FerroThemeResolver.shared.resolve(
                preferences: .init(theme: style.id, mode: mode), system: .init(isDark: mode == .light)
            )
            XCTAssertEqual(style.name, snapshot.name)
            XCTAssertEqual(style.isDark, mode != .light)
            XCTAssertEqual(style.isHighContrast, mode == .highContrast)
            XCTAssertEqual(style.canvas, Color(ferroHex: snapshot.tokens.bgCanvas))
            XCTAssertEqual(style.accent, Color(ferroHex: snapshot.tokens.accent))
            XCTAssertEqual(style.buttonRadius, CGFloat(snapshot.tokens.atomButtonRadiusPx))
            XCTAssertEqual(style.fastDuration, Double(snapshot.tokens.durFastMs) / 1000)
        }
    }

    func testSquareThemeIsSquareEverywhere() throws {
        let style = UiThemeStyle(from: try snapshot(
            #""radius_sm":0,"atom_button_radius_px":0,"atom_input_radius_px":0,"atom_badge_radius_px":0"#
        ))
        XCTAssertEqual(
            [style.radiusSm, style.radiusMd, style.radiusLg, style.buttonRadius, style.inputRadius, style.badgeRadius],
            [0, 0, 0, 0, 0, 0]
        )
        XCTAssertEqual(style.radius(upTo: 5), 0)
    }

    func testRoundThemeScalesEveryCornerFromTheSmallOne() throws {
        let style = UiThemeStyle(from: try snapshot(#""radius_sm":12"#))
        XCTAssertEqual([style.radiusSm, style.radiusMd, style.radiusLg], [12, 24, 36])
        XCTAssertEqual(style.radius(upTo: 5), 5, "Small marks keep their own size")
        XCTAssertEqual(style.panelInset(14), 14)
    }

    func testPanelContentStaysInsideTheLargestCorner() throws {
        let style = UiThemeStyle(from: try snapshot(#""radius_sm":24"#))
        let insideCorner = style.radiusLg * (1 - 0.5.squareRoot())
        XCTAssertGreaterThanOrEqual(style.panelInset(10), insideCorner)
        XCTAssertEqual(UiThemeStyle().panelInset(10), 10)
    }

    func testSpacingFollowsTheThemeUpToTwiceTheDefaultStep() throws {
        let wide = UiThemeStyle(from: try snapshot(
            #""space_xs":6,"space_sm":12,"space_md":20,"space_lg":64,"space_xl":128"#
        ))
        XCTAssertEqual([wide.spaceXs, wide.spaceSm, wide.spaceMd, wide.spaceLg, wide.spaceXl], [6, 12, 20, 32, 48])
        let usual = UiThemeStyle(from: try snapshot(#""radius_sm":12"#))
        XCTAssertEqual([usual.spaceXs, usual.spaceSm, usual.spaceMd, usual.spaceLg, usual.spaceXl], [4, 8, 12, 16, 24])
    }

    func testMotionStopsForZeroDurationsAndForReducedMotion() throws {
        let still = UiThemeStyle(from: try snapshot(#""dur_fast_ms":0,"dur_med_ms":0,"dur_slow_ms":0"#))
        let reduced = UiThemeStyle(from: try snapshot(#""dur_fast_ms":90"#, motion: .reduced))
        for style in [still, reduced, UiThemeStyle()] {
            XCTAssertNil(style.fastAnimation)
            XCTAssertNil(style.mediumAnimation)
            XCTAssertNil(style.sweepAnimation)
        }
        let moving = UiThemeStyle(from: try snapshot(#""dur_fast_ms":90,"dur_med_ms":300,"dur_slow_ms":400"#))
        XCTAssertEqual(moving.fastAnimation, Animation.easeOut(duration: 0.09))
        XCTAssertEqual(moving.mediumAnimation, Animation.easeOut(duration: 0.3))
        XCTAssertEqual(moving.sweepAnimation, Animation.easeInOut(duration: 1.25).repeatForever(autoreverses: false))
    }

    func testFontListsUseTheFirstInstalledFamily() throws {
        XCTAssertEqual(UiThemeStyle.installedFamily(in: "No Such Family, \"Helvetica\", Georgia"), "Helvetica")
        XCTAssertEqual(UiThemeStyle.installedFamily(in: "ui-monospace, Menlo"), "", "A system name stops the search")
        XCTAssertEqual(UiThemeStyle.installedFamily(in: "No Such Family"), "")
        XCTAssertEqual(UiThemeStyle.installedFamily(in: nil), "")
    }

    func testAFontThatIsNotInstalledFallsBackToTheSystemFont() throws {
        let style = UiThemeStyle(from: try snapshot(#""font_mono":"No Such Mono","font_sans":"Helvetica""#))
        XCTAssertEqual(style.monoFont(12), .system(size: 12, weight: .regular, design: .monospaced))
        XCTAssertEqual(style.numericFont(20), .custom("Helvetica", size: 20).weight(.bold).monospacedDigit())
    }

    func testBundledFontsAreFoundBeforeTheAppRegistersThem() throws {
        let style = UiThemeStyle(from: try snapshot(#""radius_sm":4"#))
        XCTAssertEqual(style.displayFamily, "Syne")
        XCTAssertEqual(style.monoFamily, "IBM Plex Mono")
    }

    func testStatusChartAndCodeColorsComeFromTheTheme() throws {
        let snapshot = try snapshot(#""radius_sm":4"#)
        let style = UiThemeStyle(from: snapshot), tokens = snapshot.tokens
        XCTAssertEqual(style.soft(.success), Color(ferroHex: tokens.successSoft))
        XCTAssertEqual(style.soft(.warning), Color(ferroHex: tokens.warningSoft))
        XCTAssertEqual(style.soft(.danger), Color(ferroHex: tokens.dangerSoft))
        XCTAssertEqual(style.soft(.accent), Color(ferroHex: tokens.accentSoft))
        XCTAssertEqual(style.tint(.danger), Color(ferroHex: tokens.danger))
        XCTAssertEqual(style.focusRing, Color(ferroHex: tokens.focusRing))
        XCTAssertEqual(style.rail, Color(ferroHex: tokens.bgRail))
        XCTAssertEqual(style.borderRow, Color(ferroHex: tokens.borderRow))
        XCTAssertEqual(style.chartSeries(0), Color(ferroHex: tokens.chartSeries1))
        XCTAssertEqual(style.chartSeries(7), Color(ferroHex: tokens.chartSeries8))
        XCTAssertEqual(style.chartSeries(8), style.chartSeries(0))
        XCTAssertEqual(style.terminalBg, Color(ferroHex: tokens.terminalBg))
    }

    func testMissingSnapshotKeepsUsableDefaults() {
        let style = UiThemeStyle()
        XCTAssertEqual([style.radiusSm, style.radiusMd, style.radiusLg], [4, 8, 12])
        XCTAssertEqual([style.spaceXs, style.spaceSm, style.spaceMd, style.spaceLg, style.spaceXl], [4, 8, 12, 16, 24])
        XCTAssertNotEqual(style.chartSeries(0), style.chartSeries(1))
        XCTAssertEqual(style.bodyFont(13), .system(size: 13, weight: .regular))
    }

    /// Text that this app places on each tinted background, in every built-in theme.
    func testTextStaysReadableOnTintedBackgrounds() throws {
        for id in FerroThemeResolver.builtInIDs {
            for mode in [FerroThemePreferences.Mode.dark, .light, .highContrast] {
                let snapshot = try FerroThemeResolver.shared.resolve(
                    preferences: .init(theme: id, mode: mode), system: .init(isDark: mode == .dark)
                )
                let tokens = snapshot.tokens
                let pairs: [(String, String, String)] = [
                    ("text on success", tokens.textPrimary, tokens.successSoft),
                    ("text on warning", tokens.textPrimary, tokens.warningSoft),
                    ("text on danger", tokens.textPrimary, tokens.dangerSoft),
                    ("text on accent", tokens.textPrimary, tokens.accentSoft),
                    ("secondary on accent", tokens.textSecondary, tokens.accentSoft),
                    ("text on reasoning", tokens.textPrimary, tokens.reasonSoft),
                    ("secondary on reasoning", tokens.textSecondary, tokens.reasonSoft),
                    ("muted on rail", tokens.textMuted, tokens.bgRail),
                    ("code", tokens.terminalFg, tokens.terminalBg),
                    ("tooltip", tokens.chartTooltipFg, tokens.chartTooltipBg),
                ]
                let minimum = snapshot.mode == .highContrast ? 7.0 : 4.5
                for (name, text, background) in pairs {
                    XCTAssertGreaterThanOrEqual(Self.contrast(text, background), minimum, "\(name) in \(id) \(mode)")
                }
            }
        }
    }

    private static func contrast(_ first: String, _ second: String) -> Double {
        func luminance(_ hex: String) -> Double {
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            let parts = [16, 8, 0].map { shift -> Double in
                let part = Double((value >> UInt32(shift)) & 0xFF) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let levels = [luminance(first), luminance(second)].sorted()
        return (levels[1] + 0.05) / (levels[0] + 0.05)
    }

    private func snapshot(_ tokens: String, motion: FerroThemePreferences.Motion = .full) throws -> FerroThemeSnapshot {
        let source = """
        {"schema_version":1,"contract_id":"@ferro/theme-schema@1","id":"sample","name":"Sample","version":"1.0.0",
         "variants":[{"mode":"dark","base":"ferro","tokens":{\(tokens)}}]}
        """
        return try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.sample", mode: .dark, motion: motion),
            source: Data(source.utf8), system: .init(isDark: true)
        )
    }
}
