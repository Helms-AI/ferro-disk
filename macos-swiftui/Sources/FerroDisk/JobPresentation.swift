import FerroDiskSentinel
import Foundation

/// One Sentinel job, in the words of the Jobs tab.
struct JobPresentation: Identifiable, Equatable {
    struct Watch: Equatable, Hashable {
        /// Nil when the job watches the whole disk.
        let path: String?
        let when: String
    }

    /// The strongest thing a job may do to files right now.
    enum Power: Equatable {
        case tells, trashes, deletes
    }

    let job: SentinelJobProfile
    let watches: [Watch]
    let does: String
    let power: Power
    /// What must be true before it touches a file.
    let conditions: [String]
    let limit: String
    /// Why it isn't running, if it isn't.
    let paused: String?

    var id: String { job.id }

    init(_ job: SentinelJobProfile, globalMode: SentinelGlobalMode, isSentinelOn: Bool, bytes: (Int64) -> String) {
        self.job = job
        watches = job.triggers.map { Self.watch($0, bytes: bytes) }
        (does, power) = Self.effect(of: job, globalMode: globalMode)
        conditions = job.action.kind.isMutating ? Self.conditions(job.guards) : []
        limit = Self.limit(job, bytes: bytes)
        paused = if !job.enabled {
            "This job is off."
        } else if !isSentinelOn {
            "Sentinel is off, so this job isn’t running."
        } else {
            nil
        }
    }

    private static func watch(_ trigger: SentinelTrigger, bytes: (Int64) -> String) -> Watch {
        switch trigger.kind {
        case .headroom:
            let percent = (trigger.headroomBelowPercent ?? 0).formatted(.number.locale(english))
            return Watch(path: nil, when: "Free space falls below \(percent)%")
        case .schedule:
            return Watch(path: trigger.pathGlob, when: "Every \(duration(minutes: trigger.intervalMinutes ?? 60, single: ""))")
        case .indexDelta, .pathWatch:
            var growth: [String] = []
            if let size = trigger.minGrowthMB { growth.append("grows by \(bytes(size * 1_048_576))") }
            if let files = trigger.minInodeDelta { growth.append("gains \(files.formatted(.number.locale(english))) files") }
            var parts: [String] = []
            if !growth.isEmpty {
                let comma = growth.count > 1 ? "," : ""
                parts.append(growth.joined(separator: ", or ") + "\(comma) within \(duration(minutes: (trigger.windowHours ?? 24) * 60, single: "a"))")
            }
            if let size = trigger.aboveSizeMB { parts.append("is larger than \(bytes(size * 1_048_576))") }
            let text = parts.isEmpty ? "grows at all" : parts.joined(separator: ", or ")
            guard let path = trigger.pathGlob, !path.isEmpty else { return Watch(path: nil, when: "Any folder " + text) }
            return Watch(path: path, when: text.prefix(1).uppercased() + text.dropFirst())
        }
    }

    private static func effect(of job: SentinelJobProfile, globalMode: SentinelGlobalMode) -> (String, Power) {
        guard job.action.kind.isMutating else { return ("It only tells you, and never changes a file.", .tells) }
        let mode = SentinelOperatingMode.resolveEffective(profileMode: job.mode, globalCeiling: globalMode)
        guard mode != .observeOnly else {
            let who = globalMode == .observeOnly ? "Sentinel" : "this job"
            return ("It only tells you, because \(who) is set to Observe & Alert.", .tells)
        }
        let deletes = mode == .guardedReclaim
        switch job.action.kind {
        case .notifyOnly, .trashPaths:
            return ("It moves what it finds to the Trash.", .trashes)
        case .directUnlinkCache:
            return deletes ? ("It deletes what it finds for good.", .deletes) : ("It moves what it finds to the Trash.", .trashes)
        case .pruneGitWorktrees:
            return deletes
                ? ("It removes the worktree for good and keeps its branch.", .deletes)
                : ("It only tells you. Removing a worktree can’t be undone, so it needs Guarded Reclaim.", .tells)
        case .toolAdapter:
            let cleaner = "\(job.action.adapter?.toolName ?? "the tool")’s own cleaner"
            return deletes
                ? ("It runs \(cleaner), which deletes for good.", .deletes)
                : ("It only tells you. \(cleaner) deletes for good, so it needs Guarded Reclaim.", .tells)
        }
    }

    private static func conditions(_ guards: SentinelGuards) -> [String] {
        var list: [String] = []
        if guards.minAgeHours > 0 {
            list.append("Nothing in it changed for \(duration(minutes: guards.minAgeHours * 60, single: "a"))")
        }
        if guards.requireGitCleanMerged { list.append("Its Git work is committed and merged") }
        if guards.requireNoOpenHandles { list.append("No program has it open") }
        if guards.requireOnAcPower { list.append("The Mac is plugged in") }
        return list + guards.excludeGlobs.map { "It isn’t in \($0)" }
    }

    private static func limit(_ job: SentinelJobProfile, bytes: (Int64) -> String) -> String {
        let budget = job.budget
        guard job.action.kind.isMutating else {
            let pause = duration(minutes: max(15, budget.cooldownMinutes), single: "an")
            return "The same message comes again after \(pause) at the earliest."
        }
        let files = budget.maxFilesPerRun.formatted(.number.locale(english))
        let pause = budget.cooldownMinutes > 0 ? ", then a pause of \(duration(minutes: budget.cooldownMinutes, single: "1"))" : ""
        return "At most \(bytes(budget.maxBytesPerRun)) and \(files) files each time\(pause)."
    }

    private static let english = Locale(identifier: "en_GB")

    /// "3 days", or with one unit "a day", "1 day" or only "day", as `single` asks.
    private static func duration(minutes: Int, single: String) -> String {
        let (count, unit) = if minutes >= 1_440, minutes % 1_440 == 0 {
            (minutes / 1_440, "day")
        } else if minutes >= 60, minutes % 60 == 0 {
            (minutes / 60, "hour")
        } else {
            (minutes, "minute")
        }
        guard count == 1 else { return "\(count.formatted(.number.locale(english))) \(unit)s" }
        let article = single.hasPrefix("a") ? (unit == "hour" ? "an" : "a") : single
        return article.isEmpty ? unit : "\(article) \(unit)"
    }
}

extension SentinelToolAdapter {
    var toolName: String {
        switch self {
        case .brewCleanup: "Homebrew"
        case .uvCache: "uv"
        case .npmCache: "npm"
        case .goModcache: "Go"
        case .dockerBuilderPrune: "Docker"
        case .simctlRuntimePrune, .simctlEraseUnused: "Xcode"
        }
    }
}

extension FerroAppModel {
    func jobRows(matching search: String) -> [JobPresentation] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return sentinelProfiles
            .filter { job in
                query.isEmpty || [job.name, job.id, job.category.displayLabel, job.description ?? ""]
                    .contains { $0.localizedCaseInsensitiveContains(query) }
            }
            .map { JobPresentation($0, globalMode: sentinelConfig.globalMode, isSentinelOn: sentinelConfig.isEnabled, bytes: formatBytes) }
    }
}

/// One line of the Activity tab.
struct SentinelEventPresentation: Equatable {
    let label: String
    let tone: StatusTone
    /// The job or recipe that did it.
    let source: String
    let isInTrash: Bool

    init(_ event: SentinelEventRecord, jobs: [SentinelJobProfile]) {
        (label, tone) = switch event.kind {
        case "dead_letter": ("Left alone", .warning)
        case "action": ("Done", .success)
        case "dry_run": ("Tried", .accent)
        case "observe": ("Told you", .neutral)
        default: ("Sentinel", .neutral)
        }
        source = event.profileId == "sentinel" || event.profileId.isEmpty
            ? "Sentinel" : jobs.first { $0.id == event.profileId }?.name ?? event.profileId
        isInTrash = event.kind == "action" && event.detail.hasPrefix("Moved to Trash")
    }
}
