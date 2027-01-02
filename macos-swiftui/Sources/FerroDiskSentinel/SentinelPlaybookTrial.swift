import CryptoKit
import Foundation

/// Follows what happens to each folder a playbook suggests, while nothing is
/// removed. Your decisions and what you do with the folder both count.
public struct SentinelPlaybookTrial: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        /// You said the suggestion was right.
        case agreed
        /// You removed the folder yourself.
        case cleared
        /// You said to keep the folder.
        case kept
        /// You worked in the folder after it was suggested.
        case usedAgain = "used_again"
        /// The same branch returned to a folder you had removed.
        case cameBack = "came_back"

        public var isGood: Bool { self == .agreed || self == .cleared }
    }

    public struct Suggestion: Codable, Sendable, Equatable {
        public var item: SentinelPlaybookItem
        public var treatment: SentinelPlaybookTreatment
        public let suggestedAt: Date
        public var outcome: Outcome?
        public var settledAt: Date?
    }

    public enum State: Sendable, Equatable {
        case running(daysLeft: Int)
        case needsMore
        case needsChange
        case passed
    }

    public struct Result: Sendable, Equatable {
        public let state: State
        /// Suggestions the current answers would still make.
        public let good: Int
        public let bad: Int
        public let undecided: Int
    }

    /// One changed answer that fits your decisions better.
    public struct Lesson: Codable, Sendable, Equatable {
        public let questionId: String
        public let prompt: String
        public let answer: SentinelPlaybookAnswer
        /// Wrong suggestions it would no longer make.
        public let spares: Int
        /// Right suggestions it would no longer make.
        public let loses: Int
        /// Suggestions you have not decided on that it would no longer make.
        public let undecided: Int
    }

    public static let lengthDays = 14
    public static let neededGood = 5
    private static let day: TimeInterval = 86_400
    private static let storedLimit = 1_000
    /// Facts are measured shortly before they are noted.
    private static let clockMargin: TimeInterval = 600

    public internal(set) var isRunning = true
    public private(set) var startedAt: Date
    public private(set) var lastChecked: Date?
    public private(set) var suggestions: [Suggestion] = []
    private var rules: String?
    private var rulesSince: Date

    public init(startedAt: Date = Date()) {
        self.startedAt = startedAt
        rulesSince = startedAt
    }

    public var keptPaths: Set<String> {
        Set(suggestions.filter { $0.outcome == .kept }.map(\.item.path))
    }

    // MARK: - Evidence

    /// Compares a new measurement with earlier suggestions, then adds new ones.
    public mutating func note(
        _ items: [SentinelPlaybookItem], by playbook: SentinelPlaybook, answers: [String: SentinelPlaybookAnswer],
        now: Date = Date(), exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        lastChecked = now
        // No folders at all is more likely a failed check than a clean Mac.
        guard !items.isEmpty else { return }
        let current = Self.fingerprint(playbook, answers)
        if let rules, rules != current { rulesSince = now }
        rules = current

        let found = Dictionary(items.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let settled = playbook.settled(answers)
        suggestions = suggestions.compactMap { earlier in
            var suggestion = earlier
            guard let item = found[earlier.item.path] else {
                guard earlier.outcome == nil || earlier.outcome == .agreed, !exists(earlier.item.path) else { return earlier }
                // Clearing build output leaves the folder, so its removal says nothing.
                guard earlier.treatment.suggestsRemoval else { return earlier.outcome == nil ? nil : earlier }
                suggestion.outcome = .cleared
                suggestion.settledAt = now
                return suggestion
            }
            switch earlier.outcome {
            case .cleared where item.texts == earlier.item.texts:
                suggestion.outcome = .cameBack
                suggestion.settledAt = now
            case nil, .agreed:
                if earlier.treatment.suggestsRemoval, let used = Self.use(of: item, after: earlier, now: now) {
                    suggestion.outcome = .usedAgain
                    suggestion.settledAt = now
                    // How long the folder had really been idle when you went back to it.
                    if let idle = earlier.item.measures[.idleDays] {
                        suggestion.item.measures[.idleDays] = idle + used.timeIntervalSince(earlier.suggestedAt) / Self.day
                    }
                } else if earlier.outcome == nil, playbook.suggestion(for: item, settled: settled) == nil {
                    return nil
                }
            default: break
            }
            return suggestion
        }

        let open = Set(suggestions.filter { [nil, .agreed, .kept].contains($0.outcome) }.map(\.item.path))
        for item in items where !open.contains(item.path) {
            guard let treatment = playbook.suggestion(for: item, settled: settled) else { continue }
            suggestions.append(Suggestion(item: item, treatment: treatment, suggestedAt: now))
        }
        trim()
    }

    /// When the folder was used after the suggestion, or nil if it was not.
    private static func use(of item: SentinelPlaybookItem, after earlier: Suggestion, now: Date) -> Date? {
        let since = earlier.settledAt ?? earlier.suggestedAt
        if let idle = item.measures[.idleDays] {
            let active = now.addingTimeInterval(-idle * day)
            if active > since.addingTimeInterval(clockMargin) { return active }
        }
        return item.flags[.uncommittedChanges] == true && earlier.item.flags[.uncommittedChanges] == false ? now : nil
    }

    public mutating func decide(
        _ item: SentinelPlaybookItem, treatment: SentinelPlaybookTreatment, agreed: Bool, now: Date = Date()
    ) {
        let index = suggestions.lastIndex { $0.item.path == item.path && $0.outcome != .cleared }
        var suggestion = index.map { suggestions[$0] }
            ?? Suggestion(item: item, treatment: treatment, suggestedAt: now)
        suggestion.item = item
        suggestion.treatment = treatment
        suggestion.outcome = agreed ? .agreed : .kept
        suggestion.settledAt = now
        if let index { suggestions[index] = suggestion } else { suggestions.append(suggestion) }
        trim()
    }

    public mutating func undoDecision(path: String) {
        for index in suggestions.indices where suggestions[index].item.path == path {
            guard [.agreed, .kept].contains(suggestions[index].outcome) else { continue }
            suggestions[index].outcome = nil
            suggestions[index].settledAt = nil
        }
    }

    /// Folders you keep are never forgotten.
    private mutating func trim() {
        var excess = suggestions.count - Self.storedLimit
        guard excess > 0 else { return }
        suggestions.removeAll { suggestion in
            guard excess > 0, suggestion.outcome != nil, suggestion.outcome != .kept else { return false }
            excess -= 1
            return true
        }
    }

    // MARK: - Result

    /// Scores the current rules on every past decision, so a changed answer is
    /// judged at once. It still has to run for the full time again.
    public func result(
        for playbook: SentinelPlaybook, answers: [String: SentinelPlaybookAnswer], now: Date = Date()
    ) -> Result {
        let settled = playbook.settled(answers)
        var good = 0, bad = 0, undecided = 0
        for suggestion in suggestions where playbook.suggestion(for: suggestion.item, settled: settled) != nil {
            switch suggestion.outcome {
            case let outcome?:
                if outcome.isGood { good += 1 } else { bad += 1 }
            case nil:
                // Left alone for a whole trial: nobody needed it.
                if now.timeIntervalSince(suggestion.suggestedAt) >= Double(Self.lengthDays) * Self.day {
                    good += 1
                } else {
                    undecided += 1
                }
            }
        }
        let since = rules == nil || rules == Self.fingerprint(playbook, answers) ? rulesSince : now
        let left = Double(Self.lengthDays) - now.timeIntervalSince(since) / Self.day
        let state: State
        if left > 0 { state = .running(daysLeft: Int(left.rounded(.up))) }
        else if bad * 10 > good { state = .needsChange }
        else if good < Self.neededGood { state = .needsMore }
        else { state = .passed }
        return Result(state: state, good: good, bad: bad, undecided: undecided)
    }

    /// Tries other answers on past decisions. Two wrong suggestions are the
    /// least that count as a pattern.
    public func lesson(for playbook: SentinelPlaybook, answers: [String: SentinelPlaybookAnswer]) -> Lesson? {
        let settled = playbook.settled(answers)
        let current = suggestions.filter { playbook.suggestion(for: $0.item, settled: settled) != nil }
        let wrong = current.filter { $0.outcome?.isGood == false }.map(\.item)
        let right = current.filter { $0.outcome?.isGood == true }.map(\.item)
        let open = current.filter { $0.outcome == nil }.map(\.item)
        guard wrong.count >= 2 else { return nil }

        var best: Lesson?
        for question in playbook.questions {
            guard let current = settled[question.id] else { continue }
            for answer in Self.alternatives(to: current, from: wrong)
                where answer != current && question.accepts(answer) {
                var changed = settled
                changed[question.id] = answer
                func dropped(_ items: [SentinelPlaybookItem]) -> Int {
                    items.filter { playbook.suggestion(for: $0, settled: changed) == nil }.count
                }
                let lesson = Lesson(questionId: question.id, prompt: question.prompt, answer: answer,
                                    spares: dropped(wrong), loses: dropped(right),
                                    undecided: dropped(open))
                guard lesson.spares >= 2, lesson.spares > lesson.loses else { continue }
                let gain = lesson.spares - lesson.loses
                if let best, (best.spares - best.loses, -best.loses, -best.undecided)
                    >= (gain, -lesson.loses, -lesson.undecided) { continue }
                best = lesson
            }
        }
        return best
    }

    private static func alternatives(
        to current: SentinelPlaybookAnswer, from wrong: [SentinelPlaybookItem]
    ) -> [SentinelPlaybookAnswer] {
        switch current {
        case .toggle(let on):
            return [.toggle(!on)]
        case .number:
            // The next whole number past each wrong folder, smallest first.
            let values = wrong.flatMap { item in
                [item.measures[.idleDays], item.measures[.bytes].map { $0 / 1_000_000_000 }].compactMap { $0 }
            }
            return Set(values.map { $0.rounded(.down) + 1 }).sorted().map { .number($0) }
        case .list(let names):
            let new = Set(wrong.flatMap { $0.texts.values }).subtracting(names)
            return new.sorted().map { .list(names + [$0]) }
        }
    }

    private static func fingerprint(_ playbook: SentinelPlaybook, _ answers: [String: SentinelPlaybookAnswer]) -> String {
        struct Rules: Encodable {
            let roots: [String]
            let groups: [SentinelPlaybookGroup]
            let answers: [String: SentinelPlaybookAnswer]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let rules = Rules(roots: playbook.roots, groups: playbook.groups, answers: playbook.settled(answers))
        let data = (try? encoder.encode(rules)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension SentinelPlaybookTreatment {
    /// Treatments a trial can prove right or wrong.
    public var isSuggestion: Bool { suggestsRemoval || self == .offerBuildCleanup }
    var suggestsRemoval: Bool { self == .suggestRemoval || self == .removeWorktree }
}

// MARK: - Storage

extension SentinelPlaybookStore {
    private static let trialInterval: TimeInterval = 6 * 3_600

    public func trial(id: String) -> SentinelPlaybookTrial? {
        guard let data = try? Data(contentsOf: trialURL(id)) else { return nil }
        return try? JSONDecoder().decode(SentinelPlaybookTrial.self, from: data)
    }

    /// Starts a trial, or continues a stopped one with what it had learned.
    public func startTrial(id: String, now: Date = Date()) throws {
        guard load().playbooks.contains(where: { $0.id == id }) else {
            throw SentinelPlaybookError.invalid("there is no playbook \(id).")
        }
        try lockingTrials {
            var trial = trial(id: id) ?? SentinelPlaybookTrial(startedAt: now)
            trial.isRunning = true
            try write(trial, to: trialURL(id))
        }
    }

    public func stopTrial(id: String) throws {
        try updateTrial(id: id) { $0.isRunning = false }
    }

    /// The app, the Sentinel helper and AI tools can all change a trial.
    @discardableResult
    public func updateTrial(
        id: String, _ change: (inout SentinelPlaybookTrial) -> Void
    ) throws -> SentinelPlaybookTrial {
        try lockingTrials {
            guard var trial = trial(id: id) else {
                throw SentinelPlaybookError.invalid("\(id) is not on trial.")
            }
            change(&trial)
            try write(trial, to: trialURL(id))
            return trial
        }
    }

    /// Runs each trial that is due. Playbooks for the same folders share one measurement.
    public func checkDueTrials(now: Date = Date(), measure: (SentinelPlaybook) -> [SentinelPlaybookItem]) {
        var measured: [[String]: [SentinelPlaybookItem]] = [:]
        for playbook in load().playbooks {
            guard let trial = trial(id: playbook.id), trial.isRunning,
                  trial.lastChecked.map({ now.timeIntervalSince($0) >= Self.trialInterval }) ?? true else { continue }
            let items = measured[playbook.roots] ?? measure(playbook)
            measured[playbook.roots] = items
            _ = try? updateTrial(id: playbook.id) {
                $0.note(items, by: playbook, answers: answers(for: playbook), now: now)
            }
        }
    }

    /// What you decided about these folders, under any playbook.
    public func decisions(roots: [String]) -> [SentinelPlaybookTrial.Suggestion] {
        load().playbooks.filter { $0.roots == roots }
            .flatMap { trial(id: $0.id)?.suggestions ?? [] }
            .filter { $0.outcome != nil }
    }

    private var trialsDirectory: URL { directory.appendingPathComponent("trials", isDirectory: true) }
    private func trialURL(_ id: String) -> URL { trialsDirectory.appendingPathComponent("\(id).json") }

    private func lockingTrials<Value>(_ body: () throws -> Value) throws -> Value {
        try FileManager.default.createDirectory(at: trialsDirectory, withIntermediateDirectories: true)
        let handle = open(trialsDirectory.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard handle >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(handle) }
        guard flock(handle, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        return try body()
    }
}
