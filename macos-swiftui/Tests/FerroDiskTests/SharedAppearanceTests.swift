import FerroUIThemeKit
import SwiftUI
import XCTest
@testable import FerroDisk

@MainActor
final class SharedAppearanceTests: XCTestCase {
    func testCoreCanReportAuditWithoutSupplyingAPalette() {
        let model = FerroAppModel(startServices: false)
        let original = model.theme
        model.consumeIrLine("""
        {"kind":"render_ir","screen":"storage_cleanup","pillar":"storage","audit_ok":false,
         "ir":{"schema_version":1,"renderer":"swiftui-ir","contract_id":"@ferro/renderer@1","title":"Disk"}}
        """)
        XCTAssertFalse(model.auditPassed)
        XCTAssertEqual(model.theme, original)
    }

    func testReleasedMidnightResolvesOffline() throws {
        let snapshot = try FerroThemeResolver.shared.resolve(
            preferences: .init(theme: "ada.midnight", mode: .dark),
            source: Self.midnight(), system: .init(isDark: false)
        )
        XCTAssertEqual(snapshot.name, "Midnight")
        XCTAssertEqual(snapshot.id, "ada.midnight")
        XCTAssertEqual(snapshot.tokens.accent, "#1d4ed8")
        XCTAssertEqual(UiThemeStyle(from: snapshot).accent, Color(ferroHex: "#1d4ed8"))
        XCTAssertEqual(snapshot.tokens.focusRing, snapshot.tokens.accent)
    }

    static func midnight() throws -> Data {
        let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: tests.appending(path: "Fixtures/midnight.ferro-theme.json"))
    }
}

extension SharedAppearanceTests {
    func testSavedChoiceAndExplicitReturnToSharedSurviveCoreFrames() throws {
        let fixture = try ThemeHome()
        defer { fixture.remove() }
        try fixture.selectMidnight()
        fixture.defaults.set("ferro", forKey: "ferro.themeOverride")
        let appearance = fixture.makeAppearance()
        let model = FerroAppModel(startServices: false, appearance: appearance)
        XCTAssertEqual(appearance.overrideID, "ferro")
        XCTAssertEqual(model.theme.id, FerroThemeSystem.current.highContrast ? "high-contrast" : "ferro")
        model.switchTheme(nil)
        XCTAssertNil(fixture.defaults.string(forKey: "ferro.themeOverride"))
        XCTAssertNil(appearance.overrideID)
        XCTAssertEqual(model.theme.id, "ada.midnight")
        XCTAssertEqual(fixture.makeAppearance().current, model.theme)
        let shared = model.theme
        model.consumeIrLine("""
        {"kind":"render_ir","screen":"storage_cleanup","pillar":"storage","theme":"ferro","audit_ok":false,
         "ir":{"schema_version":1,"renderer":"swiftui-ir","contract_id":"@ferro/renderer@1","title":"Disk","theme":{}}}
        """)
        XCTAssertFalse(model.auditPassed)
        XCTAssertEqual(model.theme, shared)
        model.switchTheme("unknown")
        XCTAssertNil(appearance.overrideID)
        model.switchTheme("paper")
        XCTAssertEqual(fixture.defaults.string(forKey: "ferro.themeOverride"), "paper")
        XCTAssertEqual(model.theme.id, FerroThemeSystem.current.highContrast ? "high-contrast" : "paper")
        XCTAssertEqual(fixture.makeAppearance().current, model.theme)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.preferences)
        XCTAssertEqual(try Data(contentsOf: fixture.package), try Self.midnight())
    }

    func testLegacyHelmsChoiceMapsToCobaltWithoutRewritingDefaultsOnLaunch() throws {
        let fixture = try ThemeHome()
        defer { fixture.remove() }
        fixture.defaults.set("helms", forKey: "ferro.themeOverride")
        let appearance = fixture.makeAppearance()
        XCTAssertEqual(appearance.overrideID, "cobalt")
        XCTAssertEqual(fixture.defaults.string(forKey: "ferro.themeOverride"), "helms")
        appearance.select(nil)
        XCTAssertNil(fixture.defaults.string(forKey: "ferro.themeOverride"))
    }

    func testMissingAndMalformedConfigurationUseEngineFallbackWithoutWriting() throws {
        let fixture = try ThemeHome()
        defer { fixture.remove() }
        let standard = try FerroThemeResolver.shared.fallback(system: .current)
        let initial = fixture.makeAppearance()
        XCTAssertEqual(initial.current, UiThemeStyle(from: standard))
        XCTAssertNil(initial.lastError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path))
        let broken = Data("{".utf8)
        try broken.write(to: fixture.file)
        let invalid = fixture.makeAppearance()
        XCTAssertEqual(invalid.current, initial.current)
        XCTAssertEqual(invalid.lastError, .invalidPreferences)
        XCTAssertEqual(try Data(contentsOf: fixture.file), broken)
        try fixture.preferences.write(to: fixture.file, options: .atomic)
        try broken.write(to: fixture.package)
        let rejected = fixture.makeAppearance()
        XCTAssertEqual(rejected.current, initial.current)
        XCTAssertEqual(rejected.lastError, .invalidTheme)
        XCTAssertEqual(try Data(contentsOf: fixture.package), broken)
    }

    func testReaderObservesAtomicChangesAndRetainsLastGoodStyle() async throws {
        let fixture = try ThemeHome()
        defer { fixture.remove() }
        let appearance = fixture.makeAppearance()
        let model = FerroAppModel(startServices: false, appearance: appearance)
        try fixture.selectMidnight()
        try await waitForUpdate { model.theme.id == "ada.midnight" }
        let first = model.theme
        if !FerroThemeSystem.current.highContrast {
            XCTAssertEqual(first.accent, Color(ferroHex: "#1d4ed8"))
        }
        try Data("{}".utf8).write(to: fixture.package, options: .atomic)
        try await waitForUpdate { appearance.lastError == .invalidTheme }
        XCTAssertEqual(model.theme, first)
        let edited = String(decoding: try Self.midnight(), as: UTF8.self)
            .replacingOccurrences(of: "Midnight", with: "Midnight Blue")
            .replacingOccurrences(of: "#1d4ed8", with: "#123456")
        try Data(edited.utf8).write(to: fixture.package, options: .atomic)
        try await waitForUpdate { model.theme.name == "Midnight Blue" && appearance.lastError == nil }
        if !FerroThemeSystem.current.highContrast {
            XCTAssertEqual(model.theme.accent, Color(ferroHex: "#123456"))
        }
    }

    private func waitForUpdate(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition())
    }
}

@MainActor
private struct ThemeHome {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ThemePresentationTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    var file: URL { home.appending(path: "appearance.json") }
    var package: URL { home.appending(path: "themes/ada.midnight.ferro-theme.json") }
    let preferences = Data(#"""
    {"schema_version":1,"theme":"ada.midnight","mode":"dark","density":"compact","motion":"reduced","revision":1}
    """#.utf8)

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        try FileManager.default.createDirectory(at: home.appending(path: "themes"), withIntermediateDirectories: true)
    }

    func selectMidnight() throws {
        try SharedAppearanceTests.midnight().write(to: package, options: .atomic)
        try preferences.write(to: file, options: .atomic)
    }

    func makeAppearance() -> DiskAppearance {
        DiskAppearance(defaults: defaults, home: home)
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }
}
