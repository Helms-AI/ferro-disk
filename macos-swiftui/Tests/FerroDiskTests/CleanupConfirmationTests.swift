import Foundation
import XCTest
@testable import FerroDisk

@MainActor
final class CleanupConfirmationTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: home)
    }

    func testStaleTargetOrKeeperAndSymlinksAreRejected() throws {
        let file = home.appendingPathComponent("target")
        let keeper = home.appendingPathComponent("keeper")
        let link = home.appendingPathComponent("link")
        for path in [file, keeper] { try Data("fixture".utf8).write(to: path) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertNil(FileIdentity.read(path: link.path))
        let expected = try [file.path: XCTUnwrap(FileIdentity.read(path: file.path)),
                            keeper.path: XCTUnwrap(FileIdentity.read(path: keeper.path))]
        XCTAssertTrue(FileIdentity.validate([file.path], expected: expected, keeper: keeper.path))
        XCTAssertFalse(FileIdentity.validate([file.path], expected: [:], keeper: keeper.path))
        XCTAssertFalse(FileIdentity.validate([keeper.path], expected: expected, keeper: keeper.path))
        try Data("fixture".utf8).write(to: keeper, options: .atomic)
        XCTAssertFalse(FileIdentity.validate([file.path], expected: expected, keeper: keeper.path))
        try Data("new".utf8).write(to: file, options: .atomic)
        XCTAssertFalse(FileIdentity.validate([file.path], expected: expected))
    }

    func testSingleSurveyMeasuresOnlyEligibleRootsAndDerivesBothTotals() async throws {
        let cache = home.appendingPathComponent("Library/Caches/Homebrew")
        let logs = home.appendingPathComponent("Library/Logs/DiagnosticReports")
        let downloads = home.appendingPathComponent("Downloads")
        for root in [cache, logs, downloads] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data(repeating: 0x77, count: 8192).write(to: root.appendingPathComponent("fixture"))
        }
        try Data(repeating: 0x66, count: 8192).write(to: downloads.appendingPathComponent("app.pkg"))
        let survey = try await CleanupSurvey.scan(home: home.path, rules: [], maxConcurrency: 2)
        XCTAssertEqual(survey.strata.map(\.fileCount), [1, 0, 1, 1])
        for category in survey.strata {
            let targets = try XCTUnwrap(survey.targets[category.id])
            XCTAssertEqual(category.bytes, targets.reduce(0) { $0 + $1.bytes })
            XCTAssertEqual(category.paths.sorted(), targets.map(\.path).sorted())
        }
        let task = Task {
            try await CleanupSurvey.scan(home: home.path, rules: [], maxConcurrency: 1)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled survey must not publish partial totals")
        } catch is CancellationError {}
    }

    func testWhatCantBeRebuiltIsNeverTickedForYou() async throws {
        let caches = ["Library/Developer/Xcode/Archives", "Library/Developer/Xcode/DerivedData", "Library/Caches/Risky"]
        for folder in caches.map(home.appendingPathComponent) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x77, count: 8192).write(to: folder.appendingPathComponent("fixture"))
        }
        let risky = CleanupRuleDescriptor(
            id: "risky", category: "c", risk: .caution, paths: [home.appendingPathComponent(caches[2]).path], description: "Careful",
            defaultSelected: false, recommendedSelected: false, requiresAppClose: false, requiredStoppedProcesses: [], stratumId: "sys_caches")
        let survey = try await CleanupSurvey.scan(home: home.path, rules: [risky], maxConcurrency: 1)
        let found = Dictionary(uniqueKeysWithValues: survey.targets.values.flatMap { $0 }.map { (URL(fileURLWithPath: $0.path).lastPathComponent, $0) })
        XCTAssertEqual(found["Archives"]?.enabled, false)
        XCTAssertEqual(found["Archives"]?.riskLabel, "Caution")
        XCTAssertEqual(found["Risky"]?.enabled, false)
        XCTAssertEqual(found["DerivedData"]?.enabled, true)

        let old = survey.targets.mapValues { $0.map { item in var item = item; item.enabled = !item.path.hasSuffix("DerivedData"); return item } }
        let ticked = CleanupSurvey.withoutRiskyTicks(old).values.flatMap { $0 }.filter(\.enabled)
        XCTAssertEqual(ticked.map(\.path), [], "an update unticks risky places, and never ticks what was unticked")
    }

    func testRefreshHonorsLastChoiceAndRejectsEarlierConfirmation() async throws {
        let logs = home.appendingPathComponent("Library/Logs/testing")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try Data(repeating: 0x66, count: 8192).write(to: logs.appendingPathComponent("log"))
        let survey = try await CleanupSurvey.scan(home: home.path, rules: [], maxConcurrency: 1)
        let model = FerroAppModel(startServices: false)
        model.strata = survey.strata
        model.strataTargets = survey.targets
        XCTAssertNil(model.cleanupConfirmation)
        model.strataTargets["logs"]?[0].enabled = false
        model.applyCleanupSurvey(survey)
        XCTAssertFalse(try XCTUnwrap(model.strataTargets["logs"]?.first?.enabled))
        XCTAssertNil(model.cleanupConfirmation)
        model.strataTargets["logs"]?[0].enabled = true
        let preview = try XCTUnwrap(model.cleanupConfirmation)
        model.logsOn = false
        XCTAssertNil(model.cleanupConfirmation)
        model.logsOn = true
        model.applyCleanupSurvey(survey)
        XCTAssertNotEqual(model.cleanupConfirmation, preview)
        model.reclaimSelectedStrata(preview)
        XCTAssertNotNil(model.statusToast)
    }
}
