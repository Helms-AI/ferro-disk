import FerroDiskSentinel
import XCTest
@testable import FerroDisk

@MainActor
final class RecipePresentationTests: XCTestCase {
    private func recipe(
        _ treatment: SentinelRecipeTreatment = .clean, id: String = "go", paths: [String] = ["/h/Library/Caches/go-build"]
    ) -> SentinelRecipe {
        SentinelRecipe(
            id: id, name: "Go build cache", area: .languages, treatment: treatment, aboveSizeMB: 1_000,
            note: "Go builds it again.", paths: paths, busy: ["go"], cleaner: nil)
    }

    private func row(
        _ recipe: SentinelRecipe, state: SentinelRecipeState = .overLimit, busyWith: [String] = [],
        allowed: [String: SentinelRecipeApproval] = [:], kept: [String] = [], on: Bool = true,
        mode: SentinelGlobalMode = .guardedReclaim
    ) -> RecipePresentation {
        RecipePresentation(
            SentinelRecipeFinding(recipe: recipe, state: state, bytes: 5_000_000_000, folders: [], busyWith: busyWith),
            allowed: allowed, kept: kept, isSentinelOn: on, mode: mode, bytes: { "\($0 / 1_000_000) MB" })
    }

    func testARowSaysHowTheSizeComparesToTheLimit() {
        XCTAssertEqual(row(recipe()).sizeNote, "Over its limit of 1048 MB")
        XCTAssertEqual(row(recipe(), state: .busy, busyWith: ["go", "gopls"]).sizeNote, "Over its limit of 1048 MB, in use by go and gopls")
        XCTAssertEqual(row(recipe(), state: .underLimit).sizeNote, "Below its limit of 1048 MB")
        XCTAssertEqual(row(recipe(), state: .unmeasured).sizeNote, "Not measured yet")
        XCTAssertEqual(row(recipe(), state: .unmeasured).size, "")
        XCTAssertEqual(row(recipe()).rowNote, "Limit 1048 MB")
        XCTAssertEqual(row(recipe(), state: .busy, busyWith: ["go"]).rowNote, "Limit 1048 MB, in use by go")
    }

    func testFoldersOnThisMacComeFirstWithTheirSizes() {
        let many = recipe(paths: ["/h/a", "/h/b", "/h/c"])
        let shown = RecipePresentation(
            SentinelRecipeFinding(
                recipe: many, state: .overLimit, bytes: 9_000_000,
                folders: [.init(path: "/h/c", bytes: 7_000_000), .init(path: "/h/a", bytes: 2_000_000)], busyWith: []),
            allowed: [:], kept: [], isSentinelOn: true, mode: .guardedReclaim, bytes: { "\($0 / 1_000_000) MB" })
        XCTAssertEqual(shown.folders, [.init(path: "/h/c", size: "7 MB"), .init(path: "/h/a", size: "2 MB")])
        XCTAssertEqual(shown.otherFolders, ["/h/b"])
    }

    func testTheGuardSaysWhatItsModeDoesToFiles() {
        XCTAssertEqual(SentinelGlobalMode.observeOnly.effect, "This mode only tells you, and changes nothing.")
        XCTAssertEqual(SentinelGlobalMode.autoTrash.effect, "This mode may move files to the Trash.")
        XCTAssertEqual(SentinelGlobalMode.guardedReclaim.effect, "This mode may delete what you allowed, for good.")
    }

    func testOnlyAnAllowedRecipeOfARunningGuardCleansItself() {
        let go = recipe(), yes = ["go": SentinelRecipeApproval(go)]
        XCTAssertEqual(row(go).permission, .notAllowed)
        XCTAssertEqual(row(go, allowed: yes).permission, .cleans)
        XCTAssertEqual(row(go, allowed: yes, on: false).permission, .waits(for: "Turn Sentinel on."))
        XCTAssertEqual(row(go, allowed: yes, mode: .autoTrash).permission, .waits(for: "Choose Guarded Reclaim, the only mode that deletes."))
        XCTAssertEqual(
            row(go, allowed: yes, on: false, mode: .observeOnly).permission,
            .waits(for: "Turn Sentinel on, and choose Guarded Reclaim, the only mode that deletes."))
    }

    func testAFolderAddedLaterNeedsANewAnswer() {
        let old = ["go": SentinelRecipeApproval(recipe())]
        let wider = recipe(paths: ["/h/Library/Caches/go-build", "/h/go/pkg/mod"])
        XCTAssertEqual(row(wider, allowed: old).permission, .changed(["/h/go/pkg/mod"]))
    }

    func testAFolderThatTheUserKeepsIsNeverCleaned() {
        let go = recipe(), yes = ["go": SentinelRecipeApproval(go)]
        XCTAssertEqual(row(go, allowed: yes, kept: ["/h/Library/Caches/go-build/01"]).permission, .kept)
        XCTAssertEqual(row(go, allowed: yes, kept: ["/h/Library/Caches"]).permission, .kept)
        XCTAssertEqual(row(go, allowed: yes, kept: ["/h/Library/Caches/go-build-old"]).permission, .cleans)
    }

    func testARecipeWithYourOwnDataCanNeverBeAllowed() {
        let sessions = recipe(.ask, id: "sessions")
        XCTAssertEqual(row(sessions, allowed: ["sessions": SentinelRecipeApproval(sessions)]).permission, .yours)
        XCTAssertFalse(row(sessions).canBeAllowed)
        XCTAssertTrue(row(recipe()).canBeAllowed)
    }

    func testAllowingSavesWhatWasShownAndStoppingTakesItBack() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let permissions = SentinelRecipePermissions(homeDirectory: home)
        let model = FerroAppModel(startServices: false)
        let go = recipe()
        let finding = SentinelRecipeFinding(recipe: go, state: .overLimit, bytes: 1, folders: [], busyWith: [])
        model.sentinelPermissions = permissions
        model.sentinelRecipes = SentinelRecipeSnapshot(findings: [finding], allowed: [:], kept: [], rejectedFiles: 0)

        model.allowRecipe(go)
        XCTAssertEqual(permissions.allowed()["go"], SentinelRecipeApproval(go))
        XCTAssertEqual(model.sentinelRecipes?.allowed["go"], SentinelRecipeApproval(go))

        model.allowRecipe(recipe(.ask, id: "sessions"))
        XCTAssertNil(permissions.allowed()["sessions"])

        model.stopRecipe(go)
        XCTAssertTrue(permissions.allowed().isEmpty)
        XCTAssertEqual(model.sentinelRecipes?.allowed.isEmpty, true)
    }
}
