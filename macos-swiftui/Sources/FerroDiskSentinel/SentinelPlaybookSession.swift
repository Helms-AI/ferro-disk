import FerroDiskScanner
import Foundation
import Observation

/// What the Playbooks screen shows and does. Folders are measured once.
/// Changing an answer only sorts them again.
@MainActor
@Observable
public final class SentinelPlaybookSession {
    public typealias Measure = @Sendable (SentinelPlaybook) async -> [SentinelPlaybookItem]
    public typealias FindModel = @Sendable () async throws -> any PlaybookModel

    public private(set) var playbooks: [SentinelPlaybook] = []
    public private(set) var drafts: [SentinelPlaybookDraft] = []
    public private(set) var selectedId = SentinelPlaybook.worktrees.id
    public private(set) var answers: [String: SentinelPlaybookAnswer] = [:]
    public private(set) var report: SentinelPlaybookReport?
    public private(set) var trial: SentinelPlaybookTrial?
    public private(set) var trialResult: SentinelPlaybookTrial.Result?
    public private(set) var lesson: SentinelPlaybookTrial.Lesson?
    public private(set) var itemCount = 0
    public private(set) var measuredAt: Date?
    public private(set) var isMeasuring = false
    public private(set) var checkedCount = 0
    public private(set) var folderCount = 0
    private var index: (any DiskIndexReading)?
    public private(set) var isWriting = false
    public private(set) var errorMessage: String?

    private let store: SentinelPlaybookStore
    private let measureItems: Measure
    private let findModel: FindModel
    private var items: [SentinelPlaybookItem] = []
    private var outcomes: [String: SentinelPlaybookTrial.Outcome] = [:]
    private var measuredRoots: [String] = []
    private var lastReload: Date?
    private var reloadGeneration = 0
    private var measuringRoots: [String]?
    private var measureTask: Task<Void, Never>?
    private var writeTask: Task<Void, Never>?

    public init(
        store: SentinelPlaybookStore = SentinelPlaybookStore(),
        loadImmediately: Bool = true,
        measure: @escaping Measure,
        findModel: @escaping FindModel = { try await SentinelModelChoiceStore().load().connect() }
    ) {
        self.store = store
        measureItems = measure
        self.findModel = findModel
        if loadImmediately { reload() } else { playbooks = [.worktrees] }
    }

    public convenience init(index: any DiskIndexReading) {
        self.init(loadImmediately: false, measure: { playbook in
            await WorktreeFactCollector().collect(roots: playbook.roots, index: index) { _, _ in }
        })
        self.index = index
    }

    public convenience init(observer: SentinelObserver) {
        self.init(measure: { @Sendable playbook in await observer.playbookItems(for: playbook) })
    }

    public var selected: SentinelPlaybook {
        draft?.playbook ?? playbooks.first { $0.id == selectedId } ?? .worktrees
    }

    /// The selected draft, or nil when a playbook is selected.
    public var draft: SentinelPlaybookDraft? { drafts.first { $0.playbook.id == selectedId } }

    public func answer(to question: SentinelPlaybookQuestion) -> SentinelPlaybookAnswer {
        answers[question.id].flatMap { question.accepts($0) ? $0 : nil } ?? question.standard
    }

    /// The screen can be rebuilt many times during a single measurement.
    public func open() async {
        if let lastReload, Date().timeIntervalSince(lastReload) < 10 {
            measureIfNeeded()
            return
        }
        reloadGeneration += 1
        let generation = reloadGeneration
        let current = selectedId
        let saved = await Task.detached(priority: .userInitiated) { [store] in
            PlaybookSelection(store: store, id: current)
        }.value
        guard !Task.isCancelled, generation == reloadGeneration else { return }
        playbooks = saved.playbooks
        drafts = saved.drafts
        selectedId = saved.id
        answers = saved.answers
        trial = saved.trial
        lastReload = Date()
        sort()
        measureIfNeeded()
    }

    /// Reads playbooks and drafts again, for example after an AI tool added one.
    public func reload() {
        reloadGeneration += 1
        lastReload = Date()
        playbooks = store.load().playbooks
        drafts = store.drafts()
        if !playbooks.contains(where: { $0.id == selectedId }) && draft == nil {
            selectedId = SentinelPlaybook.worktrees.id
        }
        answers = store.answers(for: selected)
        trial = draft == nil ? store.trial(id: selectedId) : nil
        sort()
    }

    public func select(_ id: String) {
        selectedId = id
        errorMessage = nil
        reload()
        measureIfNeeded()
    }

    public func setAnswer(_ answer: SentinelPlaybookAnswer, to question: SentinelPlaybookQuestion) {
        do {
            reloadGeneration += 1
            try store.save(answer, to: question.id, in: selected)
            answers[question.id] = answer
            errorMessage = nil
            followTrial()
            sort()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Trial

    public func startTrial() {
        change { try store.startTrial(id: selectedId) }
        followTrial()
        sort()
    }

    public func stopTrial() {
        change { try store.stopTrial(id: selectedId) }
    }

    public func decide(path: String, agreed: Bool) {
        guard trial != nil, let item = items.first(where: { $0.path == path }),
              let treatment = selected.suggestion(for: item, settled: selected.settled(answers)) else { return }
        updateTrial { $0.decide(item, treatment: treatment, agreed: agreed) }
    }

    public func undoDecision(path: String) {
        updateTrial { $0.undoDecision(path: path) }
    }

    public func useLesson() {
        guard let lesson, let question = selected.questions.first(where: { $0.id == lesson.questionId }) else { return }
        setAnswer(lesson.answer, to: question)
    }

    /// What you decided about a folder, or what you did with it.
    public func outcome(path: String) -> SentinelPlaybookTrial.Outcome? {
        outcomes[path]
    }

    private func updateTrial(_ change: (inout SentinelPlaybookTrial) -> Void) {
        do {
            reloadGeneration += 1
            trial = try store.updateTrial(id: selectedId, change)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        sort()
    }

    /// Adds the folders on screen to a running trial.
    private func followTrial() {
        guard draft == nil, trial?.isRunning == true, measuredAt != nil, measuredRoots == selected.roots else { return }
        let playbook = selected, answers = answers, items = items
        updateTrial { $0.note(items, by: playbook, answers: answers) }
    }

    public func measureIfNeeded() {
        guard measuringRoots != selected.roots else { return }
        if measuredAt == nil || measuredRoots != selected.roots {
            measure()
        } else if isMeasuring {
            measureTask?.cancel()
            measuringRoots = nil
            isMeasuring = false
        }
    }

    public func measure() {
        measureTask?.cancel()
        isMeasuring = true
        checkedCount = 0
        folderCount = 0
        let playbook = selected
        measuringRoots = playbook.roots
        measureTask = Task { [weak self, measureItems, index] in
            guard !Task.isCancelled else { return }
            let items: [SentinelPlaybookItem]
            if let index {
                items = await WorktreeFactCollector().collect(roots: playbook.roots, index: index) {
                    [weak self] checked, count in
                    await self?.setProgress(checked, total: count)
                }
            } else {
                items = await measureItems(playbook)
            }
            guard !Task.isCancelled, let self else { return }
            self.take(items, for: playbook)
        }
    }

    private func setProgress(_ checked: Int, total: Int) {
        guard !Task.isCancelled else { return }
        checkedCount = checked
        folderCount = total
    }

    public func stopMeasurement() {
        measureTask?.cancel()
        measuringRoots = nil
        isMeasuring = false
    }

    public func write(goal: String) {
        guard !isWriting, !isMeasuring else { return }
        isWriting = true
        errorMessage = nil
        let base = SentinelPlaybook.worktrees
        let decisions = store.decisions(roots: base.roots)
        let known = measuredRoots == base.roots && measuredAt != nil ? items : nil
        writeTask = Task { [weak self, store, measureItems, findModel] in
            do {
                let model = try await findModel()
                let items: [SentinelPlaybookItem]
                if let known { items = known } else { items = await measureItems(base) }
                let draft = try await SentinelPlaybookComposer(model: model)
                    .compose(goal: goal, id: store.newDraftId(), roots: base.roots, items: items,
                             decisions: decisions)
                try Task.checkCancellation()
                try store.save(draft)
                guard let self else { return }
                self.isWriting = false
                if known == nil { self.take(items, for: base) }
                self.select(draft.playbook.id)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isWriting = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func cancelWriting() {
        writeTask?.cancel()
        writeTask = nil
        isWriting = false
    }

    public func acceptDraft() {
        change { try store.acceptDraft(id: selectedId) }
    }

    public func discardDraft() {
        change { try store.discardDraft(id: selectedId) }
    }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    private func take(_ items: [SentinelPlaybookItem], for playbook: SentinelPlaybook) {
        self.items = items
        measuredRoots = playbook.roots
        itemCount = items.count
        measuredAt = Date()
        measuringRoots = nil
        isMeasuring = false
        followTrial()
        sort()
    }

    private func sort() {
        report = measuredAt == nil || measuredRoots != selected.roots
            ? nil : selected.report(on: items, answers: answers, keeping: trial?.keptPaths ?? [])
        trialResult = trial?.result(for: selected, answers: answers)
        lesson = trial?.lesson(for: selected, answers: answers)
        outcomes = Dictionary((trial?.suggestions ?? []).compactMap { suggestion in
            suggestion.outcome.map { (suggestion.item.path, $0) }
        }, uniquingKeysWith: { _, last in last })
    }
}

private struct PlaybookSelection: Sendable {
    let playbooks: [SentinelPlaybook]
    let drafts: [SentinelPlaybookDraft]
    let id: String
    let answers: [String: SentinelPlaybookAnswer]
    let trial: SentinelPlaybookTrial?

    init(store: SentinelPlaybookStore, id: String) {
        playbooks = store.load().playbooks
        drafts = store.drafts()
        let selected = drafts.first { $0.playbook.id == id }?.playbook
            ?? playbooks.first { $0.id == id } ?? .worktrees
        self.id = selected.id
        answers = store.answers(for: selected)
        trial = drafts.contains { $0.playbook.id == selected.id } ? nil : store.trial(id: selected.id)
    }
}
