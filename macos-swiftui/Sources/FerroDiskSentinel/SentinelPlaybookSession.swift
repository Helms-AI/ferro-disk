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
    public private(set) var itemCount = 0
    public private(set) var measuredAt: Date?
    public private(set) var isMeasuring = false
    public private(set) var isWriting = false
    public private(set) var errorMessage: String?

    private let store: SentinelPlaybookStore
    private let measureItems: Measure
    private let findModel: FindModel
    private var items: [SentinelPlaybookItem] = []
    private var measuredRoots: [String] = []
    private var measureTask: Task<Void, Never>?
    private var writeTask: Task<Void, Never>?

    public init(
        store: SentinelPlaybookStore = SentinelPlaybookStore(),
        measure: @escaping Measure,
        findModel: @escaping FindModel = { try await LocalPlaybookModel.find() }
    ) {
        self.store = store
        measureItems = measure
        self.findModel = findModel
        reload()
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

    /// Reads playbooks and drafts again, for example after an AI tool added one.
    public func reload() {
        playbooks = store.load().playbooks
        drafts = store.drafts()
        if !playbooks.contains(where: { $0.id == selectedId }) && draft == nil {
            selectedId = SentinelPlaybook.worktrees.id
        }
        answers = store.answers(for: selected)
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
            try store.save(answer, to: question.id, in: selected)
            answers[question.id] = answer
            errorMessage = nil
            sort()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func measureIfNeeded() {
        if measuredAt == nil || measuredRoots != selected.roots { measure() }
    }

    public func measure() {
        measureTask?.cancel()
        isMeasuring = true
        let playbook = selected
        measureTask = Task { [weak self, measureItems] in
            let items = await measureItems(playbook)
            guard !Task.isCancelled, let self else { return }
            self.take(items, for: playbook)
        }
    }

    public func write(goal: String) {
        guard !isWriting else { return }
        isWriting = true
        errorMessage = nil
        let base = SentinelPlaybook.worktrees
        let known = measuredRoots == base.roots && !items.isEmpty ? items : nil
        writeTask = Task { [weak self, store, measureItems, findModel] in
            do {
                let model = try await findModel()
                let items: [SentinelPlaybookItem]
                if let known { items = known } else { items = await measureItems(base) }
                let draft = try await SentinelPlaybookComposer(model: model)
                    .compose(goal: goal, id: store.newDraftId(), roots: base.roots, items: items)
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
        isMeasuring = false
        sort()
    }

    private func sort() {
        report = measuredAt == nil || measuredRoots != selected.roots
            ? nil : selected.report(on: items, answers: answers)
    }
}
