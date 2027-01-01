import SwiftUI
import XCTest
@testable import FerroDisk

// Resolved values supplied by a reader, independent of the portable file's sparse overrides.
private let midnight = #"""
{
    "id":"ada.midnight", "name":"Midnight", "is_dark":true, "is_high_contrast":true,
    "bg_canvas":"#102030", "bg_surface":"#203040", "bg_elevated":"#304050",
    "border_subtle":"#405060", "border_strong":"#ddeeff",
    "text_primary":"#fafbfc", "text_secondary":"#ddeeff", "text_muted":"#aabbcc",
    "accent":"#1d4ed8", "accent_fg":"#ffffff",
    "success":"#77ff99", "warning":"#ffdd77", "danger":"#ff8888",
    "font_display":"Georgia", "font_sans":"Helvetica", "font_mono":"Menlo",
    "dur_fast_ms":0, "radius_sm":0, "atom_button_radius_px":9, "atom_input_radius_px":7, "atom_badge_radius_px":3
}
"""#

@MainActor
final class ThemePresentationTests: XCTestCase {
    func testResolvedStyleUsesModeAndTokensIndependentlyOfPortableID() throws {
        let tokens = try JSONDecoder().decode(FerroThemeTokensDTO.self, from: Data(midnight.utf8))
        let style = UiThemeStyle(from: tokens)
        XCTAssertEqual(style.id, "ada.midnight")
        XCTAssertEqual(style.name, "Midnight")
        XCTAssertTrue(style.isDark)
        XCTAssertTrue(style.isHighContrast)
        XCTAssertEqual(style.panelBorder, style.borderStrong)
        XCTAssertEqual(style.canvas, Color(ferroHex: "#102030"))
        XCTAssertEqual(style.accent, Color(ferroHex: "#1d4ed8"))
        XCTAssertEqual(style.radiusSm, 0)
        XCTAssertEqual(style.displayFamily, "Georgia")
        XCTAssertEqual(style.monoFamily, "Menlo")
        XCTAssertEqual(style.bodyFont(13), Font.custom("Helvetica", size: 13).weight(.regular))
    }

    func testControlMetricsAreIndependentAndZeroMotionIsPreserved() throws {
        let tokens = try JSONDecoder().decode(FerroThemeTokensDTO.self, from: Data(midnight.utf8))
        let style = UiThemeStyle(from: tokens)
        XCTAssertEqual(style.buttonRadius, 9)
        XCTAssertEqual(style.inputRadius, 7)
        XCTAssertEqual(style.badgeRadius, 3)
        XCTAssertEqual(style.fastDuration, 0)
    }

    func testSavedChoiceAndExplicitReturnToSharedSurviveCoreFrames() throws {
        let suite = "ThemePresentationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("ferro", forKey: "ferro.themeOverride")
        let resolved = try JSONDecoder().decode(FerroThemeTokensDTO.self, from: Data(midnight.utf8))
        let reader = FixtureThemeReader(shared: UiThemeStyle(from: resolved))
        let appearance = DiskAppearance(
            defaults: defaults, presets: [reader.local],
            current: { reader.current }, setOverride: { reader.selection = $0 }
        )
        let model = FerroAppModel(startServices: false, appearance: appearance)
        XCTAssertEqual(model.theme, reader.local)
        XCTAssertEqual(reader.selection, "ferro")
        model.switchTheme(nil)
        XCTAssertNil(defaults.string(forKey: "ferro.themeOverride"))
        XCTAssertNil(reader.selection)
        XCTAssertEqual(model.theme, reader.shared)
        let updated = midnight.replacingOccurrences(of: "#1d4ed8", with: "#66bbff")
        reader.shared = UiThemeStyle(from: try JSONDecoder().decode(FerroThemeTokensDTO.self, from: Data(updated.utf8)))
        XCTAssertEqual(model.theme.accent, Color(ferroHex: "#66bbff"))
        model.consumeIrLine("""
        {"kind":"render_ir","screen":"storage_cleanup","pillar":"storage","theme":"ferro","audit_ok":false,
         "ir":{"schema_version":1,"renderer":"swiftui-ir","contract_id":"@ferro/renderer@1","title":"Disk","theme":\(midnight)}}
        """)
        XCTAssertFalse(model.auditPassed)
        XCTAssertNil(model.themeId)
        XCTAssertEqual(model.theme, reader.shared)
        model.switchTheme("unknown")
        XCTAssertNil(reader.selection)
        model.switchTheme("ferro")
        XCTAssertEqual(defaults.string(forKey: "ferro.themeOverride"), "ferro")
        XCTAssertEqual(model.theme, reader.local)
    }
}

@MainActor
@Observable
private final class FixtureThemeReader {
    let local = UiThemeStyle(from: .defaultFerro)
    var shared: UiThemeStyle
    var selection: String?
    var current: UiThemeStyle { selection == nil ? shared : local }

    init(shared: UiThemeStyle) { self.shared = shared }
}
