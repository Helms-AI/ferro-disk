import FerroDiskIdentity
import Foundation

// MARK: - Facts

/// Yes-or-no facts that Sentinel measures. A playbook can refer to them but
/// can never supply them.
public enum SentinelPlaybookFlag: String, Codable, Sendable, CaseIterable, Hashable {
    case linkedWorktree = "linked_worktree"
    case brokenLink = "broken_link"
    case primaryBranch = "primary_branch"
    case uncommittedChanges = "uncommitted_changes"
    case merged
    case sameChangesInBase = "same_changes_in_base"
    case pushed
    case inUse = "in_use"
    case locked
    case personalIgnoredFiles = "personal_ignored_files"
}

public enum SentinelPlaybookMeasure: String, Codable, Sendable, CaseIterable, Hashable {
    case idleDays = "idle_days"
    case bytes
    /// Derived from `bytes`, so thresholds and questions can use one readable unit.
    case gigabytes
}

public enum SentinelPlaybookText: String, Codable, Sendable, CaseIterable, Hashable {
    case repository
    case branch
}

/// A missing entry means "could not be determined", never "no".
public struct SentinelPlaybookItem: Codable, Sendable, Equatable {
    public let path: String
    public var flags: [SentinelPlaybookFlag: Bool]
    public var measures: [SentinelPlaybookMeasure: Double]
    public var texts: [SentinelPlaybookText: String]

    public init(
        path: String,
        flags: [SentinelPlaybookFlag: Bool] = [:],
        measures: [SentinelPlaybookMeasure: Double] = [:],
        texts: [SentinelPlaybookText: String] = [:]
    ) {
        self.path = path
        self.flags = flags
        self.measures = measures
        self.texts = texts
    }
}

// MARK: - Questions

public enum SentinelPlaybookAnswer: Sendable, Equatable {
    case number(Double)
    case toggle(Bool)
    case list([String])
}

extension SentinelPlaybookAnswer: Codable {
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let toggle = try? value.decode(Bool.self) { self = .toggle(toggle) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else { self = .list(try value.decode([String].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .number(let number): try value.encode(number)
        case .toggle(let toggle): try value.encode(toggle)
        case .list(let list): try value.encode(list)
        }
    }
}

public struct SentinelPlaybookQuestion: Identifiable, Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case number, toggle, list
    }

    public let id: String
    public let prompt: String
    public let kind: Kind
    public let standard: SentinelPlaybookAnswer
    public let minimum: Double?
    public let maximum: Double?

    public init(
        id: String, prompt: String, kind: Kind, standard: SentinelPlaybookAnswer,
        minimum: Double? = nil, maximum: Double? = nil
    ) {
        self.id = id
        self.prompt = prompt
        self.kind = kind
        self.standard = standard
        self.minimum = minimum
        self.maximum = maximum
    }

    /// The next answer up or down, in steps that suit its size, within range.
    public func stepped(from number: Double, by direction: Double) -> Double {
        let size = direction < 0 ? number * 0.999 : number
        let step: Double = size >= 50 ? 10 : size >= 20 ? 5 : size >= 1 ? 1 : 0.1
        let next = ((number + step * direction) * 100).rounded() / 100
        return min(maximum ?? .greatestFiniteMagnitude, max(minimum ?? 0, next))
    }

    public func accepts(_ answer: SentinelPlaybookAnswer) -> Bool {
        switch (kind, answer) {
        case (.number, .number(let number)):
            return number.isFinite && number >= (minimum ?? 0) && number <= (maximum ?? .greatestFiniteMagnitude)
        case (.toggle, .toggle): return true
        case (.list, .list(let list)): return list.count <= 200 && list.allSatisfy { !$0.isEmpty && $0.count <= 200 }
        default: return false
        }
    }
}

// MARK: - Conditions

public enum SentinelPlaybookNumber: Sendable, Equatable {
    case literal(Double)
    case answer(String)
}

public enum SentinelPlaybookList: Sendable, Equatable {
    case literal([String])
    case answer(String)
}

public indirect enum SentinelPlaybookCondition: Sendable, Equatable {
    case all([SentinelPlaybookCondition])
    case any([SentinelPlaybookCondition])
    case not(SentinelPlaybookCondition)
    case flag(SentinelPlaybookFlag)
    case atLeast(SentinelPlaybookMeasure, SentinelPlaybookNumber)
    case oneOf(SentinelPlaybookText, SentinelPlaybookList)
    case turnedOn(String)

    /// Nil means the facts do not settle it.
    func evaluate(
        _ item: SentinelPlaybookItem, answers: [String: SentinelPlaybookAnswer]
    ) -> Bool? {
        switch self {
        case .all(let parts):
            let results = parts.map { $0.evaluate(item, answers: answers) }
            if results.contains(false) { return false }
            return results.contains(nil) ? nil : true
        case .any(let parts):
            let results = parts.map { $0.evaluate(item, answers: answers) }
            if results.contains(true) { return true }
            return results.contains(nil) ? nil : false
        case .not(let part):
            return part.evaluate(item, answers: answers).map { !$0 }
        case .flag(let flag):
            return item.flags[flag]
        case .atLeast(let measure, let threshold):
            guard let value = measure == .gigabytes
                ? item.measures[.bytes].map({ $0 / 1_000_000_000 }) : item.measures[measure] else { return nil }
            switch threshold {
            case .literal(let number): return value >= number
            case .answer(let id):
                guard case .number(let number)? = answers[id] else { return nil }
                return value >= number
            }
        case .oneOf(let text, let options):
            guard let value = item.texts[text] else { return nil }
            switch options {
            case .literal(let list): return list.contains(value)
            case .answer(let id):
                guard case .list(let list)? = answers[id] else { return nil }
                return list.contains(value)
            }
        case .turnedOn(let id):
            guard case .toggle(let on)? = answers[id] else { return nil }
            return on
        }
    }

    var depth: Int {
        switch self {
        case .all(let parts), .any(let parts): return 1 + (parts.map(\.depth).max() ?? 0)
        case .not(let part): return 1 + part.depth
        default: return 1
        }
    }

    var hasEmptyGroup: Bool {
        switch self {
        case .all(let parts), .any(let parts): return parts.isEmpty || parts.contains(where: \.hasEmptyGroup)
        case .not(let part): return part.hasEmptyGroup
        default: return false
        }
    }

    /// Question IDs with the kind of answer each use needs.
    var answerUses: [(id: String, kind: SentinelPlaybookQuestion.Kind)] {
        switch self {
        case .all(let parts), .any(let parts): return parts.flatMap(\.answerUses)
        case .not(let part): return part.answerUses
        case .atLeast(_, .answer(let id)): return [(id, .number)]
        case .oneOf(_, .answer(let id)): return [(id, .list)]
        case .turnedOn(let id): return [(id, .toggle)]
        case .flag, .atLeast(_, .literal), .oneOf(_, .literal): return []
        }
    }
}

extension SentinelPlaybookCondition: Codable {
    private enum Key: String, CodingKey, CaseIterable {
        case all, any, not, flag, measure, text
        case atLeast = "at_least"
        case oneOf = "one_of"
        case turnedOn = "turned_on"
    }

    private struct AnswerReference: Codable { let answer: String }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        switch Set(box.allKeys) {
        case [.all]: self = .all(try box.decode([Self].self, forKey: .all))
        case [.any]: self = .any(try box.decode([Self].self, forKey: .any))
        case [.not]: self = .not(try box.decode(Self.self, forKey: .not))
        case [.flag]: self = .flag(try box.decode(SentinelPlaybookFlag.self, forKey: .flag))
        case [.turnedOn]: self = .turnedOn(try box.decode(String.self, forKey: .turnedOn))
        case [.measure, .atLeast]:
            let measure = try box.decode(SentinelPlaybookMeasure.self, forKey: .measure)
            if let reference = try? box.decode(AnswerReference.self, forKey: .atLeast) {
                self = .atLeast(measure, .answer(reference.answer))
            } else {
                self = .atLeast(measure, .literal(try box.decode(Double.self, forKey: .atLeast)))
            }
        case [.text, .oneOf]:
            let text = try box.decode(SentinelPlaybookText.self, forKey: .text)
            if let reference = try? box.decode(AnswerReference.self, forKey: .oneOf) {
                self = .oneOf(text, .answer(reference.answer))
            } else {
                self = .oneOf(text, .literal(try box.decode([String].self, forKey: .oneOf)))
            }
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "A condition must use exactly one known form."))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        switch self {
        case .all(let parts): try box.encode(parts, forKey: .all)
        case .any(let parts): try box.encode(parts, forKey: .any)
        case .not(let part): try box.encode(part, forKey: .not)
        case .flag(let flag): try box.encode(flag, forKey: .flag)
        case .turnedOn(let id): try box.encode(id, forKey: .turnedOn)
        case .atLeast(let measure, let threshold):
            try box.encode(measure, forKey: .measure)
            switch threshold {
            case .literal(let number): try box.encode(number, forKey: .atLeast)
            case .answer(let id): try box.encode(AnswerReference(answer: id), forKey: .atLeast)
            }
        case .oneOf(let text, let options):
            try box.encode(text, forKey: .text)
            switch options {
            case .literal(let list): try box.encode(list, forKey: .oneOf)
            case .answer(let id): try box.encode(AnswerReference(answer: id), forKey: .oneOf)
            }
        }
    }
}

// MARK: - Treatments

public enum SentinelPlaybookTreatment: String, Codable, Sendable, CaseIterable, Hashable {
    case keep
    case remind
    case ask
    case offerBuildCleanup = "offer_build_cleanup"
    case suggestRemoval = "suggest_removal"
    case removeWorktree = "remove_worktree"

    public var displayLabel: String {
        switch self {
        case .keep: return "Keep"
        case .remind: return "Remind me"
        case .ask: return "Ask me"
        case .offerBuildCleanup: return "Offer to clear build output"
        case .suggestRemoval: return "Suggest removal"
        case .removeWorktree: return "Ready to remove"
        }
    }

    /// Conditions that keep unsafe folders out of a group with this treatment,
    /// so that they move on to the next group. Mirrors `blockReason`.
    var requiredConditions: [SentinelPlaybookCondition] {
        switch self {
        case .keep, .remind, .ask:
            return []
        case .offerBuildCleanup:
            return [.not(.flag(.inUse))]
        case .suggestRemoval, .removeWorktree:
            let clear: [SentinelPlaybookFlag] = [
                .primaryBranch, .uncommittedChanges, .personalIgnoredFiles, .inUse, .locked,
            ]
            let finished: SentinelPlaybookCondition = self == .suggestRemoval
                ? .any([.flag(.merged), .flag(.sameChangesInBase)]) : .flag(.merged)
            return [.flag(.linkedWorktree), finished] + clear.map { .not(.flag($0)) }
        }
    }

    /// Checked against measured facts for every item, whatever the playbook
    /// says. An unknown fact counts as unsafe.
    public func blockReason(for item: SentinelPlaybookItem) -> String? {
        func known(_ flag: SentinelPlaybookFlag, _ expected: Bool) -> Bool { item.flags[flag] == expected }
        switch self {
        case .keep, .remind, .ask:
            return nil
        case .offerBuildCleanup:
            return known(.inUse, false) ? nil : "It may be in use."
        case .suggestRemoval, .removeWorktree:
            if !known(.linkedWorktree, true) { return "It is not a linked worktree." }
            if !known(.primaryBranch, false) { return "It may hold a primary branch." }
            if !known(.uncommittedChanges, false) { return "It may have uncommitted changes." }
            if !known(.personalIgnoredFiles, false) { return "It may hold ignored files that git would delete." }
            if !known(.inUse, false) { return "It may be in use." }
            if !known(.locked, false) { return "It may be locked." }
            if known(.merged, true) { return nil }
            if self == .suggestRemoval && known(.sameChangesInBase, true) { return nil }
            return "Its commits may not be in the base branch."
        }
    }
}

// MARK: - Playbook

public struct SentinelPlaybookGroup: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let reason: String
    public let when: SentinelPlaybookCondition
    public let treatment: SentinelPlaybookTreatment

    public init(
        id: String, title: String, reason: String,
        when: SentinelPlaybookCondition, treatment: SentinelPlaybookTreatment
    ) {
        self.id = id
        self.title = title
        self.reason = reason
        self.when = when
        self.treatment = treatment
    }
}

public enum SentinelPlaybookError: Error, Equatable, Sendable, LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let reason): return "Invalid playbook: \(reason)"
        }
    }
}

/// What to look at, how to sort it, what to do with each group, and what to
/// ask. The first matching group wins.
public struct SentinelPlaybook: Identifiable, Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let summary: String
    public let roots: [String]
    public let questions: [SentinelPlaybookQuestion]
    public let groups: [SentinelPlaybookGroup]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id, name, summary, roots, questions, groups
    }

    public init(
        schemaVersion: Int = Self.currentSchemaVersion, id: String, name: String, summary: String,
        roots: [String], questions: [SentinelPlaybookQuestion], groups: [SentinelPlaybookGroup]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.summary = summary
        self.roots = roots
        self.questions = questions
        self.groups = groups
    }

    /// Decodes and validates. Keys outside the format are rejected, so text
    /// from an AI cannot carry an instruction that Sentinel silently drops.
    public static func decode(_ data: Data, homeDirectory: String = NSHomeDirectory()) throws -> SentinelPlaybook {
        let playbook = try decodeUnchecked(data)
        try playbook.validate(homeDirectory: homeDirectory)
        return playbook
    }

    /// Strict about the format, but does not check the content.
    static func decodeUnchecked(_ data: Data) throws -> SentinelPlaybook {
        guard data.count <= 262_144 else { throw SentinelPlaybookError.invalid("the file is too large.") }
        let playbook: SentinelPlaybook
        do {
            playbook = try JSONDecoder().decode(SentinelPlaybook.self, from: data)
        } catch {
            throw SentinelPlaybookError.invalid("it does not match the format.")
        }
        let original = try JSONSerialization.jsonObject(with: data) as? NSDictionary
        let understood = try JSONSerialization.jsonObject(with: JSONEncoder().encode(playbook)) as? NSDictionary
        guard original == understood else { throw SentinelPlaybookError.invalid("it contains unknown fields.") }
        return playbook
    }

    public func validate(homeDirectory: String = NSHomeDirectory()) throws {
        func require(_ condition: Bool, _ reason: String) throws {
            if !condition { throw SentinelPlaybookError.invalid(reason) }
        }
        func isSlug(_ text: String) -> Bool {
            text.range(of: "^[a-z0-9][a-z0-9_-]{0,63}$", options: .regularExpression) != nil
        }
        func isReadable(_ text: String, _ limit: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= limit
        }
        try require(schemaVersion == Self.currentSchemaVersion, "schema version \(schemaVersion) is not supported.")
        try require(isSlug(id), "the ID must use lowercase letters, digits, hyphens or underscores.")
        try require(isReadable(name, 80) && isReadable(summary, 400), "the name or summary is empty or too long.")
        try require((1...8).contains(roots.count), "it needs one to eight folders.")
        for root in roots {
            try require(!root.contains { "*?{[".contains($0) }, "folders cannot contain wildcards.")
            try require(root.hasPrefix("~/") || root.hasPrefix("/"), "folders must be full paths.")
            let path = URL(fileURLWithPath: SentinelTomlCodec.expandPathPrefix(root, homeDirectory: homeDirectory))
                .standardizedFileURL.path
            let home = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
            try require(path != "/" && path != home, "a whole disk or home folder is too broad.")
            do { try SentinelTomlCodec.validateSafePathGlob(root, homeDirectory: homeDirectory) } catch {
                throw SentinelPlaybookError.invalid("folder \(root) is protected.")
            }
        }
        try require(questions.count <= 8, "it asks more than eight questions.")
        try require(Set(questions.map(\.id)).count == questions.count, "question IDs repeat.")
        for question in questions {
            try require(isSlug(question.id) && isReadable(question.prompt, 200), "a question is empty or too long.")
            try require(question.accepts(question.standard), "the standard answer to \(question.id) does not fit.")
        }
        try require((1...20).contains(groups.count), "it needs one to twenty groups.")
        try require(Set(groups.map(\.id)).count == groups.count, "group IDs repeat.")
        let kinds = Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0.kind) })
        var used: Set<String> = []
        for group in groups {
            try require(isSlug(group.id) && isReadable(group.title, 80) && isReadable(group.reason, 300),
                        "a group title or reason is empty or too long.")
            try require(group.when.depth <= 6 && !group.when.hasEmptyGroup,
                        "the condition for \(group.id) is empty or too deep.")
            for use in group.when.answerUses {
                try require(kinds[use.id] == use.kind, "\(group.id) uses \(use.id), which is missing or the wrong kind.")
                used.insert(use.id)
            }
        }
        try require(used == Set(kinds.keys), "a question has no effect.")
    }
}

extension SentinelPlaybookCondition {
    private enum Settled {
        case always, never
        case depends(SentinelPlaybookCondition)
    }

    /// The condition with these questions fixed at their answers. Nil means it
    /// can no longer match anything.
    func fixing(_ answers: [String: SentinelPlaybookAnswer]) -> SentinelPlaybookCondition? {
        switch settled(answers) {
        case .depends(let condition): return condition
        case .never: return nil
        case .always: return .any([.flag(.linkedWorktree), .not(.flag(.linkedWorktree))])
        }
    }

    private func settled(_ answers: [String: SentinelPlaybookAnswer]) -> Settled {
        switch self {
        case .turnedOn(let id):
            guard case .toggle(let on)? = answers[id] else { return .depends(self) }
            return on ? .always : .never
        case .atLeast(let measure, .answer(let id)):
            guard case .number(let number)? = answers[id] else { return .depends(self) }
            return .depends(.atLeast(measure, .literal(number)))
        case .oneOf(let text, .answer(let id)):
            guard case .list(let list)? = answers[id] else { return .depends(self) }
            return list.isEmpty ? .never : .depends(.oneOf(text, .literal(list)))
        case .not(let part):
            switch part.settled(answers) {
            case .always: return .never
            case .never: return .always
            case .depends(let condition): return .depends(.not(condition))
            }
        case .all(let parts):
            var kept: [SentinelPlaybookCondition] = []
            for part in parts {
                switch part.settled(answers) {
                case .never: return .never
                case .always: continue
                case .depends(let condition): kept.append(condition)
                }
            }
            return kept.isEmpty ? .always : .depends(.all(kept))
        case .any(let parts):
            var kept: [SentinelPlaybookCondition] = []
            for part in parts {
                switch part.settled(answers) {
                case .always: return .always
                case .never: continue
                case .depends(let condition): kept.append(condition)
                }
            }
            return kept.isEmpty ? .never : .depends(.any(kept))
        case .flag, .atLeast(_, .literal), .oneOf(_, .literal):
            return .depends(self)
        }
    }
}

extension SentinelPlaybook {
    /// The same playbook without these questions, which keep their standard answer.
    func removingQuestions(_ ids: Set<String>) -> SentinelPlaybook {
        let fixed = Dictionary(uniqueKeysWithValues: questions.filter { ids.contains($0.id) }.map { ($0.id, $0.standard) })
        let groups = groups.compactMap { group in
            group.when.fixing(fixed).map {
                SentinelPlaybookGroup(id: group.id, title: group.title, reason: group.reason,
                                      when: $0, treatment: group.treatment)
            }
        }
        // Dropping a group can leave another question with no use.
        let used = Set(groups.flatMap { $0.when.answerUses.map(\.id) })
        return SentinelPlaybook(schemaVersion: schemaVersion, id: id, name: name, summary: summary, roots: roots,
                                questions: questions.filter { used.contains($0.id) }, groups: groups)
    }

    /// The same playbook with each treatment's safety conditions written in.
    func withRequiredConditions() -> SentinelPlaybook {
        let safer = groups.map { group -> SentinelPlaybookGroup in
            let own: [SentinelPlaybookCondition]
            if case .all(let parts) = group.when { own = parts } else { own = [group.when] }
            let missing = group.treatment.requiredConditions.filter { !own.contains($0) }
            guard !missing.isEmpty else { return group }
            return SentinelPlaybookGroup(id: group.id, title: group.title, reason: group.reason,
                                         when: .all(missing + own), treatment: group.treatment)
        }
        return SentinelPlaybook(schemaVersion: schemaVersion, id: id, name: name, summary: summary,
                                roots: roots, questions: questions, groups: safer)
    }
}

// MARK: - Report

public struct SentinelPlaybookReportItem: Codable, Sendable, Equatable {
    public let path: String
    public let bytes: Int64?
    /// Set when the safety rule overruled the playbook.
    public let heldBecause: String?

    enum CodingKeys: String, CodingKey {
        case path, bytes
        case heldBecause = "held_because"
    }
}

public struct SentinelPlaybookReportGroup: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let reason: String
    public let treatment: SentinelPlaybookTreatment
    public let items: [SentinelPlaybookReportItem]
    public var knownBytes: Int64 { items.reduce(0) { $0 + ($1.bytes ?? 0) } }
}

/// Describes what a playbook would do. Nothing here changes the disk.
public struct SentinelPlaybookReport: Codable, Sendable, Equatable {
    public static let heldGroupId = "held-for-safety"
    public static let unsortedGroupId = "needs-a-look"
    public static let keptByYouGroupId = "kept-by-you"

    public let playbookId: String
    public let groups: [SentinelPlaybookReportGroup]

    enum CodingKeys: String, CodingKey {
        case playbookId = "playbook_id"
        case groups
    }
}

extension SentinelPlaybook {
    /// Every question with your answer, or the standard one if yours does not fit.
    func settled(_ answers: [String: SentinelPlaybookAnswer]) -> [String: SentinelPlaybookAnswer] {
        Dictionary(uniqueKeysWithValues: questions.map { question in
            (question.id, answers[question.id].flatMap { question.accepts($0) ? $0 : nil } ?? question.standard)
        })
    }

    /// What this playbook suggests doing with an item, if that is safe.
    func suggestion(
        for item: SentinelPlaybookItem, settled: [String: SentinelPlaybookAnswer]
    ) -> SentinelPlaybookTreatment? {
        let (group, held) = place(item, settled: settled)
        guard held == nil, let treatment = group?.treatment, treatment.isSuggestion else { return nil }
        return treatment
    }

    private func place(
        _ item: SentinelPlaybookItem, settled: [String: SentinelPlaybookAnswer]
    ) -> (group: SentinelPlaybookGroup?, heldBecause: String?) {
        let group = groups.first { $0.when.evaluate(item, answers: settled) == true }
        return (group, group?.treatment.blockReason(for: item))
    }

    public func report(
        on items: [SentinelPlaybookItem], answers: [String: SentinelPlaybookAnswer] = [:],
        keeping keptPaths: Set<String> = []
    ) -> SentinelPlaybookReport {
        let settled = settled(answers)
        var sorted: [String: [SentinelPlaybookReportItem]] = [:]
        for item in items {
            let (group, held) = place(item, settled: settled)
            let isKept = held == nil && group?.treatment.isSuggestion == true && keptPaths.contains(item.path)
            let destination = isKept ? SentinelPlaybookReport.keptByYouGroupId : held != nil
                ? SentinelPlaybookReport.heldGroupId : group?.id ?? SentinelPlaybookReport.unsortedGroupId
            sorted[destination, default: []].append(SentinelPlaybookReportItem(
                path: item.path, bytes: item.measures[.bytes].map { Int64($0) }, heldBecause: held))
        }
        var result = groups.compactMap { group in
            sorted[group.id].map {
                SentinelPlaybookReportGroup(id: group.id, title: group.title, reason: group.reason,
                                            treatment: group.treatment, items: $0)
            }
        }
        if let kept = sorted[SentinelPlaybookReport.keptByYouGroupId] {
            result.append(SentinelPlaybookReportGroup(
                id: SentinelPlaybookReport.keptByYouGroupId, title: "Folders you chose to keep",
                reason: "Sentinel will not suggest these again.", treatment: .keep, items: kept))
        }
        if let held = sorted[SentinelPlaybookReport.heldGroupId] {
            result.append(SentinelPlaybookReportGroup(
                id: SentinelPlaybookReport.heldGroupId, title: "Held for safety",
                reason: "The playbook asked for more than the facts allow.", treatment: .keep, items: held))
        }
        if let unsorted = sorted[SentinelPlaybookReport.unsortedGroupId] {
            result.append(SentinelPlaybookReportGroup(
                id: SentinelPlaybookReport.unsortedGroupId, title: "Needs a look",
                reason: "No group fits, or a fact could not be read.", treatment: .ask, items: unsorted))
        }
        return SentinelPlaybookReport(playbookId: id, groups: result)
    }

    // MARK: - Shipped playbook

    public static let worktrees = SentinelPlaybook(
        id: "worktrees",
        name: "Git worktrees",
        summary: "Sorts worktrees by whether removing them could lose work.",
        roots: ["~/.worktrees"],
        questions: [
            SentinelPlaybookQuestion(
                id: "idle_days", prompt: "How many idle days before a merged worktree can go?",
                kind: .number, standard: .number(2), minimum: 2, maximum: 365),
            SentinelPlaybookQuestion(
                id: "kept_repositories", prompt: "Which repositories should always be left alone?",
                kind: .list, standard: .list([])),
            SentinelPlaybookQuestion(
                id: "offer_build_cleanup", prompt: "Offer to clear build output from pushed worktrees?",
                kind: .toggle, standard: .toggle(true)),
        ],
        groups: [
            SentinelPlaybookGroup(
                id: "kept", title: "Repositories you keep", reason: "You asked Sentinel to leave these alone.",
                when: .oneOf(.repository, .answer("kept_repositories")), treatment: .keep),
            SentinelPlaybookGroup(
                id: "in-use", title: "In use now", reason: "A program is working in this folder.",
                when: .flag(.inUse), treatment: .keep),
            SentinelPlaybookGroup(
                id: "protected", title: "Locked or primary", reason: "Locked, or holding a main branch.",
                when: .any([.flag(.locked), .flag(.primaryBranch)]), treatment: .keep),
            SentinelPlaybookGroup(
                id: "broken", title: "Broken git links", reason: "Git no longer recognizes this worktree.",
                when: .flag(.brokenLink), treatment: .ask),
            SentinelPlaybookGroup(
                id: "not-worktrees", title: "Not worktrees", reason: "These folders have no git link.",
                when: .not(.flag(.linkedWorktree)), treatment: .ask),
            SentinelPlaybookGroup(
                id: "uncommitted", title: "Uncommitted changes", reason: "Removing these would lose work.",
                when: .flag(.uncommittedChanges), treatment: .remind),
            SentinelPlaybookGroup(
                id: "ignored-files", title: "Finished, with ignored files",
                reason: "Git would delete ignored files that are not build output.",
                when: .all([.any([.flag(.merged), .flag(.sameChangesInBase)]), .flag(.personalIgnoredFiles)]),
                treatment: .ask),
            SentinelPlaybookGroup(
                id: "merged-idle", title: "Merged and idle", reason: "The base branch has every commit.",
                when: .all([.flag(.merged), .atLeast(.idleDays, .answer("idle_days"))]), treatment: .removeWorktree),
            SentinelPlaybookGroup(
                id: "merged-recent", title: "Merged, used recently", reason: "Waiting for the idle period to pass.",
                when: .flag(.merged), treatment: .keep),
            SentinelPlaybookGroup(
                id: "same-changes", title: "Same changes already in base",
                reason: "The commits differ, but each change is in the base branch.",
                when: .all([.flag(.sameChangesInBase), .atLeast(.idleDays, .answer("idle_days"))]),
                treatment: .suggestRemoval),
            SentinelPlaybookGroup(
                id: "pushed", title: "Pushed, not merged", reason: "The code stays. Build output can be rebuilt.",
                when: .all([.flag(.pushed), .turnedOn("offer_build_cleanup")]), treatment: .offerBuildCleanup),
            SentinelPlaybookGroup(
                id: "pushed-kept", title: "Pushed, not merged", reason: "The work is not finished.",
                when: .flag(.pushed), treatment: .keep),
            SentinelPlaybookGroup(
                id: "only-here", title: "Commits only on this Mac", reason: "No remote branch has these commits.",
                when: .not(.flag(.pushed)), treatment: .remind),
        ])
}

// MARK: - Storage

/// Playbooks you add, and your answers. Answers live apart from playbooks, so
/// a rewritten playbook keeps them.
public struct SentinelPlaybookStore: Sendable {
    let directory: URL
    private let homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
        directory = AppFolders.current.settings(home: homeDirectory)
            .appendingPathComponent("sentinel/playbooks", isDirectory: true)
    }

    /// The shipped playbooks plus valid files. A file can replace a shipped one.
    public func load() -> (playbooks: [SentinelPlaybook], rejected: [String: String]) {
        var found = [SentinelPlaybook.worktrees.id: SentinelPlaybook.worktrees]
        var rejected: [String: String] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "json" {
            do {
                let playbook = try SentinelPlaybook.decode(Data(contentsOf: file), homeDirectory: homeDirectory)
                guard file.deletingPathExtension().lastPathComponent == playbook.id else {
                    throw SentinelPlaybookError.invalid("the file name and ID differ.")
                }
                found[playbook.id] = playbook
            } catch {
                rejected[file.lastPathComponent] = error.localizedDescription
            }
        }
        return (found.values.sorted { $0.id < $1.id }, rejected)
    }

    public func answers(for playbook: SentinelPlaybook) -> [String: SentinelPlaybookAnswer] {
        guard let data = try? Data(contentsOf: answersURL(playbook.id)) else { return [:] }
        return (try? JSONDecoder().decode([String: SentinelPlaybookAnswer].self, from: data)) ?? [:]
    }

    public func save(_ answer: SentinelPlaybookAnswer, to questionId: String, in playbook: SentinelPlaybook) throws {
        guard let question = playbook.questions.first(where: { $0.id == questionId }) else {
            throw SentinelPlaybookError.invalid("there is no question \(questionId).")
        }
        guard question.accepts(answer) else {
            throw SentinelPlaybookError.invalid("that answer does not fit \(questionId).")
        }
        var all = answers(for: playbook)
        all[questionId] = answer
        try write(all, to: answersURL(playbook.id))
    }

    // MARK: - Drafts

    private var draftsDirectory: URL { directory.appendingPathComponent("drafts", isDirectory: true) }

    /// A new ID for a draft, so it can never replace an existing playbook.
    public func newDraftId() -> String {
        let taken = Set(load().playbooks.map(\.id) + drafts().map(\.playbook.id))
        return (1...).lazy.map { "ai-worktrees-\($0)" }.first { !taken.contains($0) } ?? "ai-worktrees"
    }

    public func save(_ draft: SentinelPlaybookDraft) throws {
        try draft.playbook.validate(homeDirectory: homeDirectory)
        try write(draft, to: draftsDirectory.appendingPathComponent("\(draft.playbook.id).json"))
    }

    public func drafts() -> [SentinelPlaybookDraft] {
        let files = (try? FileManager.default.contentsOfDirectory(at: draftsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let draft = try? JSONDecoder().decode(SentinelPlaybookDraft.self, from: data),
                  draft.playbook.id == file.deletingPathExtension().lastPathComponent,
                  (try? draft.playbook.validate(homeDirectory: homeDirectory)) != nil else { return nil }
            return draft
        }
    }

    /// Turns a draft into a playbook and starts its trial. It still only reports.
    public func acceptDraft(id: String) throws {
        guard let draft = drafts().first(where: { $0.playbook.id == id }) else {
            throw SentinelPlaybookError.invalid("there is no draft \(id).")
        }
        let target = directory.appendingPathComponent("\(id).json")
        guard !load().playbooks.contains(where: { $0.id == id }),
              !FileManager.default.fileExists(atPath: target.path) else {
            throw SentinelPlaybookError.invalid("a playbook named \(id) already exists.")
        }
        try write(draft.playbook, to: target)
        try discardDraft(id: id)
        try startTrial(id: id)
    }

    public func discardDraft(id: String) throws {
        guard drafts().contains(where: { $0.playbook.id == id }) else {
            throw SentinelPlaybookError.invalid("there is no draft \(id).")
        }
        try FileManager.default.removeItem(at: draftsDirectory.appendingPathComponent("\(id).json"))
    }

    func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private func answersURL(_ id: String) -> URL {
        directory.appendingPathComponent("answers", isDirectory: true).appendingPathComponent("\(id).json")
    }
}
