import Foundation

public struct SentinelAlert: Codable, Sendable, Equatable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

public protocol SentinelAlertPresenter: Sendable {
    func present(_ alert: SentinelAlert)
}

/// Turns findings into notifications. The pipeline already spaces out repeated
/// findings; low space has no finding, so its cooldown is kept here.
public actor SentinelAlertDesk {
    private let cooldownLedger: any SentinelCooldownLedger
    private let presenter: any SentinelAlertPresenter

    public init(
        presenter: any SentinelAlertPresenter, cooldownLedger: any SentinelCooldownLedger = InMemoryCooldownLedger()
    ) {
        self.presenter = presenter
        self.cooldownLedger = cooldownLedger
    }

    public func report(_ matches: [SentinelActionMatch], now: Date = Date()) {
        let groups = Dictionary(grouping: matches) { [$0.profileId, $0.executed ? "cleaned" : "found"] }
        for (_, found) in groups.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
            guard let largest = found.max(by: { $0.bytes < $1.bytes }) else { continue }
            let size = Self.size(found.reduce(0) { $0 + $1.bytes })
            let name = URL(fileURLWithPath: largest.path).lastPathComponent
            let body: String
            switch (largest.executed, found.count) {
            case (true, 1): body = "Cleaned up \(name), which used \(size)."
            case (true, let count): body = "Cleaned up \(count) folders, which used \(size)."
            case (false, 1): body = "\(name) uses \(size). Nothing was removed."
            case (false, let count):
                body = "\(count) folders use \(size). The largest is \(name). Nothing was removed."
            }
            presenter.present(SentinelAlert(title: largest.profileName, body: body))
        }
    }

    public func report(_ cleanups: [SentinelRecipeCleanup]) {
        for cleanup in cleanups {
            let body = cleanup.problems.first.map { "Could not clean up everything. \($0)" }
                ?? "Cleaned up about \(Self.size(cleanup.freedBytes))."
            presenter.present(SentinelAlert(title: cleanup.recipeName, body: body))
        }
    }

    /// An update gave an allowed recipe more to delete.
    public func askAgain(about recipes: [SentinelRecipe], now: Date = Date()) async {
        for recipe in recipes {
            let key = "changed-recipe|\(recipe.id)"
            if let last = await cooldownLedger.lastRunDate(forProfileId: key),
               now.timeIntervalSince(last) < 7 * 86_400 { continue }
            await cooldownLedger.recordRun(forProfileId: key, at: now)
            presenter.present(SentinelAlert(
                title: recipe.name,
                body: "Automatic cleanup is paused, because this recipe now cleans something new. Ask your agent to show it."))
        }
    }

    public func reportLowSpace(
        _ headroom: SentinelHeadroomStatus?, profiles: [SentinelJobProfile], now: Date = Date()
    ) async {
        guard let headroom else { return }
        for profile in profiles where profile.enabled {
            let limits = profile.triggers.filter { $0.kind == .headroom }.compactMap(\.headroomBelowPercent)
            guard let limit = limits.max(), headroom.freePercent < limit else { continue }
            let key = "low-space|\(profile.id)"
            let quiet = Double(
                max(SentinelGuardedPipeline.shortestAlertGapMinutes, profile.budget.cooldownMinutes) * 60)
            if let last = await cooldownLedger.lastRunDate(forProfileId: key),
               now.timeIntervalSince(last) < quiet { continue }
            await cooldownLedger.recordRun(forProfileId: key, at: now)
            presenter.present(SentinelAlert(
                title: "\(headroom.volumeName) is low on space",
                body: "\(Self.size(headroom.availableBytes)) free, "
                    + String(format: "%.1f%% of the disk.", headroom.freePercent)))
        }
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// The daemon has no app identity of its own, so the FerroDisk app binary posts
/// the notification and exits.
public struct AppAlertPresenter: SentinelAlertPresenter {
    private static let flag = "--post-notification"

    public init() {}

    public static func alert(in arguments: [String]) -> SentinelAlert? {
        guard arguments.count == 4, arguments[1] == flag else { return nil }
        return SentinelAlert(title: arguments[2], body: arguments[3])
    }

    public func present(_ alert: SentinelAlert) {
        guard let helper = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return }
        let app = helper.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MacOS/FerroDisk")
        guard FileManager.default.isExecutableFile(atPath: app.path) else { return }
        let process = Process()
        process.executableURL = app
        process.arguments = [Self.flag, alert.title, alert.body]
        do { try process.run() } catch {
            fputs("ferrodisk-sentinel: could not post a notification: \(error.localizedDescription)\n", stderr)
        }
    }
}
