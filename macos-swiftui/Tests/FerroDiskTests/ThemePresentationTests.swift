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
}
