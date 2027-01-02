import Foundation

/// Replays a playbook on measured facts, under many possible answers, and
/// lists what is wrong with it. No AI is involved.
public struct SentinelPlaybookReplay: Sendable {
    public let report: SentinelPlaybookReport
    /// Mistakes that make the playbook unfit to show.
    public let problems: [String]
    /// Questions that could not matter for any folder, real or imagined.
    public let pointlessQuestions: Set<String>
    /// True things the user should know, which may be fine for their goal.
    public let notes: [String]

    public init(of playbook: SentinelPlaybook, on items: [SentinelPlaybookItem]) {
        let standard = Dictionary(uniqueKeysWithValues: playbook.questions.map { ($0.id, $0.standard) })
        let report = playbook.report(on: items)
        var problems: [String] = []
        var notes: [String] = []
        var pointless: Set<String> = []

        // Some questions matter only when a switch is on or off.
        func switched(_ on: Bool) -> [String: SentinelPlaybookAnswer] {
            standard.mapValues { if case .toggle = $0 { return .toggle(on) } else { return $0 } }
        }
        let starts = [standard, switched(true), switched(false)]
        let imagined = Self.variations(of: items)
        var unsafe: Set<String> = []

        func check(_ question: SentinelPlaybookQuestion, on items: [SentinelPlaybookItem]) -> Bool {
            var hasEffect = false
            for start in starts {
                let before = playbook.report(on: items, answers: start)
                unsafe.formUnion(Self.heldReasons(before))
                for answer in Self.probes(for: question, items: items) {
                    var answers = start
                    answers[question.id] = answer
                    let after = playbook.report(on: items, answers: answers)
                    unsafe.formUnion(Self.heldReasons(after))
                    if Self.placement(after) != Self.placement(before) { hasEffect = true }
                }
            }
            return hasEffect
        }
        unsafe.formUnion(Self.heldReasons(report))
        for question in playbook.questions where !check(question, on: items) {
            if check(question, on: imagined) {
                notes.append("No folder is affected by this question today: \(question.prompt)")
            } else {
                pointless.insert(question.id)
            }
        }
        for reason in unsafe.sorted() {
            problems.append("A group asks to remove or clean folders that are not safe: \(reason) Tighten its condition.")
        }

        let unsorted = Self.count(SentinelPlaybookReport.unsortedGroupId, in: report)
        if unsorted > Self.count(SentinelPlaybookReport.unsortedGroupId, in: SentinelPlaybook.worktrees.report(on: items)) {
            notes.append("\(unsorted) folders match no group, so they are listed under \"Needs a look\".")
        }

        let onlyHere = Set(items.filter(Self.holdsOnlyCopy).map(\.path))
        for group in report.groups where group.treatment == .keep {
            let silent = group.items.filter { onlyHere.contains($0.path) }.count
            if silent > 0 {
                notes.append("""
                    "\(group.title)" says nothing about \(silent) idle folders with uncommitted changes, or commits \
                    that exist only on this Mac.
                    """)
            }
        }
        self.report = report
        self.problems = problems
        pointlessQuestions = pointless
        self.notes = notes
    }

    /// Work that would be gone if this Mac were, in a folder nobody is using.
    private static func holdsOnlyCopy(_ item: SentinelPlaybookItem) -> Bool {
        guard item.flags[.linkedWorktree] == true, item.flags[.inUse] == false,
              (item.measures[.idleDays] ?? 0) >= 2 else { return false }
        return item.flags[.uncommittedChanges] == true
            || (item.flags[.merged] == false && item.flags[.sameChangesInBase] == false && item.flags[.pushed] == false)
    }

    /// Each distinct set of facts, at several sizes and ages. This tells a
    /// question that is wired up wrongly from one that no folder needs yet.
    private static func variations(of items: [SentinelPlaybookItem]) -> [SentinelPlaybookItem] {
        var seen: Set<[SentinelPlaybookFlag: Bool]> = []
        var result: [SentinelPlaybookItem] = []
        for item in items where seen.insert(item.flags).inserted {
            for gigabytes in [0.01, 0.3, 0.8, 1.5, 3, 8, 30, 200] {
                for days in [0.5, 2.5, 6, 10, 20, 45, 120, 500] {
                    var copy = SentinelPlaybookItem(
                        path: "\(result.count)", flags: item.flags, measures: item.measures, texts: item.texts)
                    copy.measures[.bytes] = gigabytes * 1_000_000_000
                    copy.measures[.idleDays] = days
                    result.append(copy)
                }
            }
        }
        return result
    }

    private static func heldReasons(_ report: SentinelPlaybookReport) -> [String] {
        report.groups.filter { $0.id == SentinelPlaybookReport.heldGroupId }.flatMap { $0.items.compactMap(\.heldBecause) }
    }

    private static func count(_ id: String, in report: SentinelPlaybookReport) -> Int {
        report.groups.first { $0.id == id }?.items.count ?? 0
    }

    private static func placement(_ report: SentinelPlaybookReport) -> [String: SentinelPlaybookTreatment] {
        var result: [String: SentinelPlaybookTreatment] = [:]
        for group in report.groups {
            for item in group.items { result[item.path] = group.treatment }
        }
        return result
    }

    private static func probes(
        for question: SentinelPlaybookQuestion, items: [SentinelPlaybookItem]
    ) -> [SentinelPlaybookAnswer] {
        let candidates: [SentinelPlaybookAnswer]
        switch question.standard {
        case .toggle(let on):
            candidates = [.toggle(!on)]
        case .number(let number):
            let low = question.minimum ?? 0, high = question.maximum ?? max(number * 20, 100)
            candidates = [low, number / 2, number * 2, number * 5, (low + high) / 2, high].map { .number($0) }
        case .list:
            let names = SentinelPlaybookText.allCases.flatMap { text in items.compactMap { $0.texts[text] } }
            candidates = [.list([]), .list(Array(Set(names).sorted().prefix(200)))]
        }
        return candidates.filter(question.accepts)
    }
}

/// Folders that share the same facts, as one line. This is all an AI sees: no
/// paths, repository names or branch names.
struct PlaybookFactTable {
    private struct Row {
        var count = 0
        var bytes = 0.0
        var idle: [Double] = []
    }

    static func text(for items: [SentinelPlaybookItem], report: SentinelPlaybookReport? = nil) -> String {
        var treatments: [String: SentinelPlaybookTreatment] = [:]
        for group in report?.groups ?? [] {
            for item in group.items { treatments[item.path] = group.treatment }
        }
        var rows: [String: Row] = [:]
        for item in items {
            let isWorktree = item.flags[.linkedWorktree] == true && item.flags[.brokenLink] == false
            let yes = SentinelPlaybookFlag.allCases.filter { item.flags[$0] == true }.map(\.rawValue)
            let unknown = isWorktree
                ? SentinelPlaybookFlag.allCases.filter { item.flags[$0] == nil }.map(\.rawValue) : []
            var key = yes.isEmpty ? "no flag is true" : yes.joined(separator: ", ")
            if !unknown.isEmpty { key += "; unknown: " + unknown.joined(separator: ", ") }
            if (item.measures[.bytes] ?? 0) >= 1_000_000_000 { key += "; 1 GB or more each" }
            if let treatment = treatments[item.path] { key += " -> " + treatment.rawValue }
            rows[key, default: Row()].count += 1
            rows[key]?.bytes += item.measures[.bytes] ?? 0
            if let idle = item.measures[.idleDays] { rows[key]?.idle.append(idle) }
        }
        return rows.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(40).map { key, row in
            let idle = row.idle.sorted()
            let days = idle.isEmpty ? "idle time unknown" : String(format: "idle %.0f to %.0f days", idle[0], idle[idle.count - 1])
            return String(format: "%d folders, %.1f GB in total, %@: ", row.count, row.bytes / 1e9, days) + key
        }.joined(separator: "\n")
    }
}
