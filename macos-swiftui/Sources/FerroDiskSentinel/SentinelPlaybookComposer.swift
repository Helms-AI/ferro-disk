import Foundation

public struct SentinelPlaybookDraft: Codable, Sendable, Equatable {
    public let playbook: SentinelPlaybook
    public let goal: String
    public let model: String
    public let rounds: Int
    /// What the replay and the second AI pass still noticed. Shown, never hidden.
    public let concerns: [String]
}

public enum SentinelPlaybookComposerError: Error, Equatable, Sendable, LocalizedError {
    case emptyGoal
    case nothingToSort
    case noGoodDraft([String])

    public var errorDescription: String? {
        switch self {
        case .emptyGoal: return "Describe what you want in up to 1,000 characters."
        case .nothingToSort: return "There are no folders to sort."
        case .noGoodDraft(let problems):
            return "No draft passed the checks. " + problems.joined(separator: " ")
        }
    }
}

/// Writes a playbook for a goal: draft, replay on real facts, have a second AI
/// pass look for lost work, then revise. Only a draft that passes the replay
/// is returned.
public struct SentinelPlaybookComposer: Sendable {
    private struct Review: Decodable {
        struct Mismatch: Decodable {
            let group: String
            let problem: String
        }
        let mismatches: [Mismatch]
    }

    private let model: any PlaybookModel
    private let maxRounds: Int
    private let timeBudget: TimeInterval
    private let homeDirectory: String

    public init(
        model: any PlaybookModel, maxRounds: Int = 3, timeBudget: TimeInterval = 90,
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.model = model
        self.maxRounds = maxRounds
        self.timeBudget = timeBudget
        self.homeDirectory = homeDirectory
    }

    public func compose(
        goal rawGoal: String, id: String, roots: [String], items: [SentinelPlaybookItem],
        decisions: [SentinelPlaybookTrial.Suggestion] = []
    ) async throws -> SentinelPlaybookDraft {
        let goal = rawGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty, goal.count <= 1_000 else { throw SentinelPlaybookComposerError.emptyGoal }
        guard !items.isEmpty else { throw SentinelPlaybookComposerError.nothingToSort }

        let wrong = decisions.filter { $0.outcome?.isGood == false }.map(\.item)
        let right = decisions.filter { $0.outcome?.isGood == true }.map(\.item)
        var request = "The folders, grouped by facts:\n\(PlaybookFactTable.text(for: items))"
        if !wrong.isEmpty {
            request += "\n\nRemoval was suggested, but the user kept or went back to these:\n"
                + PlaybookFactTable.text(for: wrong)
        }
        if !right.isEmpty {
            request += "\n\nRemoval was suggested, and the user agreed:\n" + PlaybookFactTable.text(for: right)
        }
        request += "\n\nThe user's goal: \(goal)"
        let started = Date()
        var message = request
        var problems: [String] = []
        var passed: SentinelPlaybookDraft?

        for round in 1...maxRounds {
            if round > 1, Date().timeIntervalSince(started) > timeBudget { break }
            let text = try await model.reply(system: Self.writerRules, user: message, schema: Self.playbookSchema)
            do {
                var (playbook, removed) = try decode(text, id: id, roots: roots)
                var replay = SentinelPlaybookReplay(of: playbook, on: items)
                if !replay.pointlessQuestions.isEmpty {
                    removed += playbook.questions.filter { replay.pointlessQuestions.contains($0.id) }.map(\.prompt)
                    playbook = playbook.removingQuestions(replay.pointlessQuestions)
                    try playbook.validate(homeDirectory: homeDirectory)
                    replay = SentinelPlaybookReplay(of: playbook, on: items)
                }
                problems = replay.problems
                if problems.isEmpty {
                    let concerns = removed.map { "Sentinel removed a question because no answer could matter: \($0)" }
                        + replay.notes + Self.repeatedMistakes(of: playbook, on: wrong)
                        + (try await review(playbook, goal: goal, replay: replay, items: items))
                    let draft = SentinelPlaybookDraft(
                        playbook: playbook, goal: goal, model: model.name, rounds: round, concerns: concerns)
                    if concerns.isEmpty { return draft }
                    // One more try to answer the review. Keep whichever has fewer concerns.
                    if let earlier = passed { return concerns.count < earlier.concerns.count ? draft : earlier }
                    passed = draft
                    problems = concerns
                }
            } catch let error as SentinelPlaybookError {
                problems = [error.localizedDescription]
            }
            message = """
                \(request)

                Your last playbook:
                \(text)

                Problems found when it was tested:
                \(problems.map { "- " + $0 }.joined(separator: "\n"))

                Write the whole playbook again with these problems fixed.
                """
        }
        if let passed { return passed }
        throw SentinelPlaybookComposerError.noGoodDraft(problems)
    }

    private static func repeatedMistakes(
        of playbook: SentinelPlaybook, on wrong: [SentinelPlaybookItem]
    ) -> [String] {
        let settled = playbook.settled([:])
        let count = wrong.filter { playbook.suggestion(for: $0, settled: settled) != nil }.count
        guard count > 0 else { return [] }
        return ["It would again suggest \(count) folder\(count == 1 ? "" : "s") that you kept or went back to."]
    }

    /// The ID, version and folders come from Sentinel, never from the model.
    /// Questions that nothing uses are dropped, and returned by their prompt.
    private func decode(_ text: String, id: String, roots: [String]) throws -> (SentinelPlaybook, [String]) {
        guard var object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw SentinelPlaybookError.invalid("the reply is not a JSON object.")
        }
        object["id"] = id
        object["roots"] = roots
        object["schema_version"] = SentinelPlaybook.currentSchemaVersion
        let written = try SentinelPlaybook.decodeUnchecked(JSONSerialization.data(withJSONObject: object))
        let used = Set(written.groups.flatMap { $0.when.answerUses.map(\.id) })
        let unused = written.questions.filter { !used.contains($0.id) }
        let playbook = written.removingQuestions([]).withRequiredConditions()
        try playbook.validate(homeDirectory: homeDirectory)
        return (playbook, unused.map(\.prompt))
    }

    private func review(
        _ playbook: SentinelPlaybook, goal: String, replay: SentinelPlaybookReplay, items: [SentinelPlaybookItem]
    ) async throws -> [String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = try await model.reply(
            system: Self.reviewerRules,
            user: """
                The user's goal: \(goal)

                The playbook:
                \(String(decoding: try encoder.encode(playbook), as: UTF8.self))

                What it does with the standard answers:
                \(PlaybookFactTable.text(for: items, report: replay.report))
                """,
            schema: Self.reviewSchema)
        guard let review = try? JSONDecoder().decode(Review.self, from: Data(text.utf8)) else {
            return ["The second AI pass gave no usable answer."]
        }
        // Ignore remarks about groups that do not exist.
        return review.mismatches.prefix(3).compactMap { mismatch in
            playbook.groups.first { $0.id == mismatch.group }.map {
                "The AI reviewer doubts \"\($0.title)\": \(mismatch.problem.prefix(300))"
            }
        }
    }

    // MARK: - Instructions

    private static let vocabulary = """
        - Flags: \(SentinelPlaybookFlag.allCases.map(\.rawValue).joined(separator: ", ")).
        - merged: the base branch has every commit. same_changes_in_base: the base branch has each change under a \
        different commit. pushed: a remote has the commits. personal_ignored_files: ignored files, such as .env, that \
        are not build output.
        - Commits exist only on this Mac when merged, same_changes_in_base and pushed are all false.
        - Treatments: keep (say nothing), remind (tell the user it needs attention), ask (the user decides), \
        offer_build_cleanup (clear build output only, the code stays), suggest_removal, remove_worktree.
        - suggest_removal and remove_worktree are safe only for a linked_worktree that is merged, with none of \
        uncommitted_changes, personal_ignored_files, in_use, locked or primary_branch. suggest_removal may also use \
        same_changes_in_base in place of merged. offer_build_cleanup needs in_use to be false.
        """

    private static let writerRules = """
        You write Sentinel playbooks. A playbook sorts Git worktree folders into groups, gives each group one \
        treatment, and asks the user questions that change the result. Reply with one JSON object only.
        - Groups are tried in order and the first match wins. Put protective groups first. Cover every folder.
        - Conditions: {"all":[..]}, {"any":[..]}, {"not":..}, {"flag":FLAG}, {"measure":"idle_days" or "gigabytes",\
        "at_least":NUMBER or {"answer":QUESTION_ID}}, {"text":"repository" or "branch","one_of":[..] or \
        {"answer":QUESTION_ID}}, {"turned_on":QUESTION_ID}. Nest them at most five deep.
        \(vocabulary)
        - Sentinel adds those safety conditions to each removal group itself. Folders that fail them move on to the \
        next group, so never repeat them, and make sure a later group covers what is left.
        - Uncommitted changes exist only on this Mac, even in a pushed or merged folder. Folders whose only copy is \
        here usually deserve remind or ask, not keep.
        - An unknown flag matches neither the flag nor its opposite.
        - Ask one to five questions that fit the goal. Each must be used by a condition of its kind: number in \
        at_least, list in one_of, toggle in turned_on. Its answer must be able to change a folder's treatment. standard is the answer used until the user changes it. Give \
        each number question a sensible minimum and maximum, in the unit its measure uses.
        - IDs use lowercase letters, digits and hyphens. Write titles, reasons and questions in short, plain English.
        """

    private static let reviewerRules = """
        You check whether a Sentinel playbook that someone else wrote does what the user asked for. Sentinel has \
        already made sure that nothing unsafe is removed, so do not comment on safety, lost work or backups.
        \(vocabulary)
        Compare each result line with the user's goal. List a mismatch only when the goal clearly asks for a \
        different treatment for those folders. Give the group's id and say what the goal asks for, in one short \
        sentence. If the playbook fits the goal, return an empty list. Reply with one JSON object only.
        """

    private static let reviewSchema = Data(#"""
        {"type":"object","properties":{"mismatches":{"type":"array","maxItems":3,"items":{"type":"object",
         "properties":{"group":{"type":"string"},"problem":{"type":"string"}},
         "required":["group","problem"],"additionalProperties":false}}},
         "required":["mismatches"],"additionalProperties":false}
        """#.utf8)

    private static let playbookSchema: Data = {
        func values<Value: CaseIterable & RawRepresentable>(_ type: Value.Type) -> [String] where Value.RawValue == String {
            type.allCases.map(\.rawValue)
        }
        func object(_ properties: [String: Any], optional: Set<String> = []) -> [String: Any] {
            ["type": "object", "properties": properties, "additionalProperties": false,
             "required": properties.keys.filter { !optional.contains($0) }.sorted()]
        }
        let condition: [String: Any] = ["$ref": "#/$defs/condition"]
        let text: [String: Any] = ["type": "string"], number: [String: Any] = ["type": "number"]
        let list: [String: Any] = ["type": "array", "items": text]
        let several: [String: Any] = ["type": "array", "items": condition, "minItems": 1]
        let answer = object(["answer": text])
        let measures = values(SentinelPlaybookMeasure.self).filter { $0 != SentinelPlaybookMeasure.bytes.rawValue }
        let forms: [[String: Any]] = [
            object(["all": several]), object(["any": several]), object(["not": condition]),
            object(["flag": ["enum": values(SentinelPlaybookFlag.self)]]),
            object(["measure": ["enum": measures], "at_least": ["anyOf": [number, answer]]]),
            object(["text": ["enum": values(SentinelPlaybookText.self)], "one_of": ["anyOf": [list, answer]]]),
            object(["turned_on": text]),
        ]
        let question = object([
            "id": text, "prompt": text, "kind": ["enum": values(SentinelPlaybookQuestion.Kind.self)],
            "standard": ["anyOf": [number, ["type": "boolean"], list]], "minimum": number, "maximum": number,
        ], optional: ["minimum", "maximum"])
        let group = object([
            "id": text, "title": text, "reason": text, "when": condition,
            "treatment": ["enum": values(SentinelPlaybookTreatment.self)],
        ])
        var schema = object([
            "name": text, "summary": text,
            "questions": ["type": "array", "items": question, "minItems": 1, "maxItems": 8],
            "groups": ["type": "array", "items": group, "minItems": 1, "maxItems": 20],
        ])
        schema["$defs"] = ["condition": ["anyOf": forms]]
        return (try? JSONSerialization.data(withJSONObject: schema)) ?? Data("{}".utf8)
    }()
}
