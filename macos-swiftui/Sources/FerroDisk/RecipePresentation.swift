import FerroDiskSentinel
import Foundation

/// Everything the Overview needs to know about recipes, read at one moment.
struct SentinelRecipeSnapshot: Sendable, Equatable {
    let findings: [SentinelRecipeFinding]
    var allowed: [String: SentinelRecipeApproval]
    let kept: [String]
    let rejectedFiles: Int
}

/// One recipe, in the words of the Overview.
struct RecipePresentation: Identifiable, Equatable {
    struct Folder: Equatable, Hashable {
        let path: String
        let size: String
    }

    /// Whether Sentinel may clean this by itself.
    enum Permission: Equatable {
        case notAllowed
        case cleans
        /// Allowed, but a setting still holds it back.
        case waits(for: String)
        /// It names folders that the user hasn't seen.
        case changed([String])
        /// The user marked a folder in it, or around it, as Keep.
        case kept
        /// The user's own data, which Sentinel never cleans.
        case yours
    }

    let recipe: SentinelRecipe
    let state: SentinelRecipeState
    let size: String
    let limit: String
    let sizeNote: String
    /// What a row adds to the heading of its group.
    let rowNote: String
    let permission: Permission
    /// Measured folders, largest first.
    let folders: [Folder]
    /// Covered too, but without a size. Most are not on this Mac.
    let otherFolders: [String]

    var id: String { recipe.id }
    var canBeAllowed: Bool { recipe.treatment == .clean }
    var isOverLimit: Bool { state == .overLimit || state == .busy }

    init(
        _ finding: SentinelRecipeFinding, allowed: [String: SentinelRecipeApproval], kept: [String],
        isSentinelOn: Bool, mode: SentinelGlobalMode, bytes: (Int64) -> String
    ) {
        recipe = finding.recipe
        state = finding.state
        folders = finding.folders.map { Folder(path: $0.path, size: bytes($0.bytes)) }
        let measured = Set(finding.folders.map(\.path))
        otherFolders = finding.recipe.paths.filter { !measured.contains($0) }
        size = finding.state == .unmeasured ? "" : bytes(finding.bytes)
        limit = bytes(finding.recipe.aboveSizeMB * 1_048_576)
        let users = finding.busyWith.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        rowNote = finding.state == .busy ? "Limit \(limit), in use by \(users)" : "Limit \(limit)"
        sizeNote = switch finding.state {
        case .overLimit: "Over its limit of \(limit)"
        case .busy: "Over its limit of \(limit), in use by \(users)"
        case .underLimit: "Below its limit of \(limit)"
        case .unmeasured: "Not measured yet"
        }
        permission = Self.permission(
            finding.recipe, approval: allowed[finding.recipe.id], kept: kept, isSentinelOn: isSentinelOn, mode: mode)
    }

    private static func permission(
        _ recipe: SentinelRecipe, approval: SentinelRecipeApproval?, kept: [String], isSentinelOn: Bool,
        mode: SentinelGlobalMode
    ) -> Permission {
        guard recipe.treatment == .clean else { return .yours }
        if recipe.isKept(by: kept) { return .kept }
        guard let approval else { return .notAllowed }
        guard approval.covers(recipe) else { return .changed(recipe.paths.filter { !approval.folders.contains($0) }) }
        let chooseMode = "hoose Guarded Reclaim, the only mode that deletes."
        switch (isSentinelOn, mode == .guardedReclaim) {
        case (true, true): return .cleans
        case (false, true): return .waits(for: "Turn Sentinel on.")
        case (true, false): return .waits(for: "C" + chooseMode)
        case (false, false): return .waits(for: "Turn Sentinel on, and c" + chooseMode)
        }
    }
}

extension FerroAppModel {
    var recipeRows: [RecipePresentation] {
        guard let snapshot = sentinelRecipes else { return [] }
        return snapshot.findings.map {
            RecipePresentation(
                $0, allowed: snapshot.allowed, kept: snapshot.kept, isSentinelOn: sentinelConfig.isEnabled,
                mode: sentinelConfig.globalMode, bytes: formatBytes)
        }
    }

    /// Lets Sentinel clean exactly the folders of `recipe`, as they were shown.
    func allowRecipe(_ recipe: SentinelRecipe) {
        guard recipe.treatment == .clean else { return }
        changePermissions("Sentinel may now clean \(recipe.name).") { try $0.allow([recipe]) }
    }

    func stopRecipe(_ recipe: SentinelRecipe) {
        changePermissions("Sentinel no longer cleans \(recipe.name).") { try $0.stop([recipe.id]) }
    }

    private func changePermissions(_ done: String, _ change: (SentinelRecipePermissions) throws -> Void) {
        do {
            try change(sentinelPermissions)
            sentinelRecipes?.allowed = sentinelPermissions.allowed()
            showToast(done)
        } catch {
            showToast("This could not be saved: \(error.localizedDescription)")
        }
    }
}
