import AppKit
import FerroDiskSentinel
import SwiftUI

// MARK: - Sub-Tab: Playbooks (Report Only)

struct SentinelPlaybooksTabView: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var session: SentinelPlaybookSession

    @State private var showsGoalSheet = false

    var body: some View {
        VStack(spacing: 12) {
            PlaybookToolbar(session: session) { showsGoalSheet = true }
            if let message = session.errorMessage {
                PlaybookNotice(icon: "exclamationmark.triangle", tint: theme.danger, text: message)
            }
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(spacing: 12) {
                        if let draft = session.draft {
                            PlaybookDraftPanel(draft: draft, onAccept: session.acceptDraft, onDiscard: session.discardDraft)
                        }
                        PlaybookQuestionsPanel(session: session)
                        if session.draft == nil { PlaybookTrialPanel(session: session) }
                    }
                }
                .frame(width: 300)
                PlaybookGroupList(session: session)
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await session.open() }
        .sheet(isPresented: $showsGoalSheet) {
            PlaybookGoalSheet(onClose: { showsGoalSheet = false }) { goal in
                showsGoalSheet = false
                session.write(goal: goal)
            }
            .environment(\.uiTheme, theme)
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
    }
}

// MARK: - Toolbar

private struct PlaybookToolbar: View {
    @Environment(\.uiTheme) private var theme
    let session: SentinelPlaybookSession
    let onWrite: () -> Void

    private var options: [ThemedMenuOption<String>] {
        session.playbooks.map { ThemedMenuOption(value: $0.id, label: $0.name) }
            + session.drafts.map { ThemedMenuOption(value: $0.playbook.id, label: $0.playbook.name, detail: "Draft") }
    }

    private var status: String {
        if session.isWriting { return "Writing a draft. This usually takes one to two minutes." }
        if session.isMeasuring {
            return session.folderCount == 0 ? "Finding folders…" : "\(session.checkedCount) of \(session.folderCount) folders checked"
        }
        guard let date = session.measuredAt else { return "Not checked yet" }
        return "\(session.itemCount) folders checked at \(date.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        HStack(spacing: 10) {
            ThemedMenuPicker(selection: session.selectedId, options: options, minWidth: 180, maxWidth: 280) {
                session.select($0)
            }
            Text(status)
                .font(theme.bodyFont(12))
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
            Spacer(minLength: 8)
            if session.isMeasuring {
                SecondaryActionButton(title: "Stop", icon: "stop.circle", action: session.stopMeasurement)
            } else if !session.isWriting {
                SecondaryActionButton(title: "Check Again", icon: "arrow.clockwise", action: session.measure)
            }
            if session.isWriting {
                SecondaryActionButton(title: "Stop Writing", icon: "stop.circle") { session.cancelWriting() }
            } else if !session.isMeasuring {
                SecondaryActionButton(title: "Write with AI…", icon: "wand.and.stars", action: onWrite)
            }
        }
    }
}

private struct PlaybookNotice: View {
    @Environment(\.uiTheme) private var theme
    let icon: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tint)
            Text(text)
                .font(theme.bodyFont(12))
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Draft

private struct PlaybookDraftPanel: View {
    @Environment(\.uiTheme) private var theme
    let draft: SentinelPlaybookDraft
    let onAccept: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        SurfacePanel(highlighted: true, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Draft to review")
                    .font(theme.displayFont(13.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text("Your goal: \(draft.goal)")
                    .font(theme.bodyFont(12))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !draft.concerns.isEmpty {
                    Text("Check before accepting")
                        .font(theme.bodyFont(12, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                    ForEach(Array(draft.concerns.enumerated()), id: \.offset) { _, concern in
                        PlaybookNotice(icon: "exclamationmark.circle", tint: theme.warning, text: concern)
                    }
                }
                Text("Written by \(draft.model)")
                    .font(theme.bodyFont(11))
                    .foregroundStyle(theme.textMuted)
                HStack(spacing: 8) {
                    PrimaryActionButton(title: "Accept Draft", action: onAccept)
                    SecondaryActionButton(title: "Discard", action: onDiscard)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Questions

private struct PlaybookQuestionsPanel: View {
    @Environment(\.uiTheme) private var theme
    let session: SentinelPlaybookSession

    var body: some View {
        SurfacePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                Text(session.selected.summary)
                    .font(theme.bodyFont(12))
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(session.selected.questions) { question in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(question.prompt)
                            .font(theme.bodyFont(12.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        PlaybookAnswerControl(question: question, answer: session.answer(to: question)) {
                            session.setAnswer($0, to: question)
                        }
                    }
                }
                Text("Playbooks only report for now. Nothing is removed.")
                    .font(theme.bodyFont(11.5))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PlaybookAnswerControl: View {
    let question: SentinelPlaybookQuestion
    let answer: SentinelPlaybookAnswer
    let onChange: (SentinelPlaybookAnswer) -> Void

    var body: some View {
        switch answer {
        case .number(let number):
            let lower = question.stepped(from: number, by: -1), higher = question.stepped(from: number, by: 1)
            SentinelNumericStepperControl(
                valueText: number.formatted(.number.precision(.fractionLength(0...2))),
                canDecrement: lower != number, canIncrement: higher != number,
                onDecrement: { onChange(.number(lower)) }, onIncrement: { onChange(.number(higher)) })
                .fixedSize()
        case .toggle(let on):
            ThemedSwitch(isOn: on, accessibilityLabel: question.prompt) { onChange(.toggle(!on)) }
        case .list(let names):
            SentinelChipListControl(items: names, placeholder: "Add a name") { onChange(.list($0)) }
        }
    }
}

// MARK: - Trial

private struct PlaybookTrialPanel: View {
    @Environment(\.uiTheme) private var theme
    let session: SentinelPlaybookSession

    private var status: String {
        guard let trial = session.trial, let result = session.trialResult else {
            return "For two weeks, Sentinel notes what you do with each folder it suggests, and learns from it."
        }
        guard trial.isRunning else { return "Stopped. Your decisions still count." }
        switch result.state {
        case .running(let days): return "Running, with \(days) day\(days == 1 ? "" : "s") to go."
        case .needsMore:
            return "Still running. It needs \(SentinelPlaybookTrial.neededGood) right suggestions to pass."
        case .needsChange: return "Too many suggestions were wrong. Change an answer to try again."
        case .passed: return "Passed. It still only reports."
        }
    }

    var body: some View {
        SurfacePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Trial")
                    .font(theme.displayFont(13.5, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                line(status)
                if session.trial != nil, let result = session.trialResult {
                    VStack(spacing: 5) {
                        count("Right", result.good, help: "You agreed, removed the folder yourself or left it alone for two weeks.")
                        count("Wrong", result.bad, help: "You kept the folder, went back to it or brought it back.")
                        count("Not decided", result.undecided, help: "Open a group to agree or keep a folder.")
                    }
                }
                if let lesson = session.lesson { lessonView(lesson) }
                if session.trial?.isRunning == true {
                    SecondaryActionButton(title: "Stop Trial", action: session.stopTrial)
                } else {
                    SecondaryActionButton(title: session.trial == nil ? "Start Trial" : "Continue Trial",
                                          action: session.startTrial)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(theme.bodyFont(12))
            .foregroundStyle(theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func count(_ label: String, _ number: Int, help: String) -> some View {
        HStack {
            Text(label).foregroundStyle(theme.textMuted)
            Spacer()
            Text("\(number)").foregroundStyle(theme.textPrimary)
        }
        .font(theme.bodyFont(12))
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private func lessonView(_ lesson: SentinelPlaybookTrial.Lesson) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Suggested change")
                .font(theme.bodyFont(12, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
            line("\(lesson.prompt) \(Self.text(lesson.answer))")
            line("This would have avoided \(lesson.spares) wrong suggestions"
                + (lesson.loses == 0 ? "." : " and missed \(lesson.loses) right one\(lesson.loses == 1 ? "" : "s")."))
            if lesson.undecided > 0 {
                line("It would also drop \(lesson.undecided) suggestion\(lesson.undecided == 1 ? "" : "s") you have not decided on.")
            }
            SecondaryActionButton(title: "Use This Answer", action: session.useLesson)
        }
    }

    private static func text(_ answer: SentinelPlaybookAnswer) -> String {
        switch answer {
        case .number(let number): return number.formatted(.number.precision(.fractionLength(0...2)))
        case .toggle(let on): return on ? "Yes" : "No"
        case .list(let names): return names.formatted(.list(type: .and))
        }
    }
}

// MARK: - Groups

private struct PlaybookGroupList: View {
    @Environment(\.uiTheme) private var theme
    let session: SentinelPlaybookSession

    @State private var openId: String?

    var body: some View {
        if let report = session.report, report.groups.isEmpty && !session.isMeasuring {
            Text("No folders matched this playbook.")
                .font(theme.bodyFont(12.5))
                .foregroundStyle(theme.textSecondary)
        } else if let report = session.report {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(report.groups) { group in
                        PlaybookGroupRow(session: session, group: group, isOpen: openId == group.id) {
                            openId = openId == group.id ? nil : group.id
                        }
                    }
                }
            }
            .opacity(session.isMeasuring ? 0.6 : 1)
        } else {
            SurfacePanel(padding: 24) {
                Text(session.isMeasuring ? "Checking folder sizes and Git status…" : "Check your folders to see how they are sorted.")
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct PlaybookGroupRow: View {
    @Environment(\.uiTheme) private var theme
    let session: SentinelPlaybookSession
    let group: SentinelPlaybookReportGroup
    let isOpen: Bool
    let onToggle: () -> Void

    private static let shownItems = 10

    private var tint: Color {
        switch group.treatment {
        case .keep: return theme.textMuted
        case .remind, .ask: return theme.warning
        case .offerBuildCleanup, .suggestRemoval, .removeWorktree: return theme.success
        }
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    private var groupSize: String {
        let unsized = group.items.filter { $0.bytes == nil }.count
        if unsized == group.items.count { return "Size unknown" }
        return unsized == 0 ? size(group.knownBytes) : "At least \(size(group.knownBytes))"
    }

    var body: some View {
        SurfacePanel(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: onToggle) {
                    HStack(spacing: 12) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .frame(width: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.title)
                                .font(theme.bodyFont(13, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text(group.reason)
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        SentinelStatusTag(label: group.treatment.displayLabel, tint: tint)
                            .fixedSize()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("\(group.items.count) folder\(group.items.count == 1 ? "" : "s")")
                                .font(theme.bodyFont(12, weight: .medium))
                                .foregroundStyle(theme.textPrimary)
                            Text(groupSize)
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        .frame(width: 118, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.wholeArea)
                .accessibilityValue(Text(isOpen ? "Open" : "Closed"))

                if isOpen { items }
            }
        }
    }

    private var items: some View {
        // Folders you have agreed on make room for those that still need a decision.
        let sorted = group.items.sorted { first, second in
            let agreed = (session.outcome(path: first.path) == .agreed, session.outcome(path: second.path) == .agreed)
            return agreed.0 == agreed.1 ? (first.bytes ?? -1) > (second.bytes ?? -1) : !agreed.0
        }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(sorted.prefix(Self.shownItems), id: \.path) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((item.path as NSString).abbreviatingWithTildeInPath)
                            .font(theme.monoFont(11.5))
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.path)
                        if let reason = item.heldBecause {
                            Text(reason).font(theme.bodyFont(11)).foregroundStyle(theme.textMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(item.bytes.map(size) ?? "Size unknown")
                        .font(theme.bodyFont(11.5))
                        .foregroundStyle(theme.textMuted)
                    decision(for: item.path)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                    } label: {
                        Image(systemName: "folder").font(.system(size: 11.5)).foregroundStyle(theme.textSecondary)
                    }
                    .buttonStyle(.wholeArea)
                    .help("Show in Finder")
                    .accessibilityLabel(Text("Show in Finder"))
                }
            }
            if sorted.count > Self.shownItems {
                Text("And \(sorted.count - Self.shownItems) more")
                    .font(theme.bodyFont(11.5))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(.leading, 24)
    }

    @ViewBuilder
    private func decision(for path: String) -> some View {
        if session.trial != nil {
            if group.id == SentinelPlaybookReport.keptByYouGroupId {
                choice("Undo", path: path) { session.undoDecision(path: path) }
            } else if group.treatment.isSuggestion, session.outcome(path: path) == .agreed {
                Text("Agreed").font(theme.bodyFont(11.5)).foregroundStyle(theme.textMuted)
                choice("Undo", path: path) { session.undoDecision(path: path) }
            } else if group.treatment.isSuggestion {
                choice("Agree", path: path) { session.decide(path: path, agreed: true) }
                choice("Keep", path: path) { session.decide(path: path, agreed: false) }
            }
        }
    }

    private func choice(_ title: String, path: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(theme.bodyFont(11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))
        }
        .buttonStyle(.wholeArea)
        .fixedSize()
        .accessibilityLabel(Text("\(title) \((path as NSString).lastPathComponent)"))
    }
}

// MARK: - Goal Sheet

private struct PlaybookGoalSheet: View {
    @Environment(\.uiTheme) private var theme
    let onClose: () -> Void
    let onWrite: (String) -> Void

    @State private var goal = ""
    @State private var models: [SentinelModelOption] = []
    @State private var chosen: String?
    @State private var saveProblem: String?

    private static func key(_ provider: SentinelModelProvider, _ model: String) -> String { "\(provider.rawValue) \(model)" }
    private var chosenModel: SentinelModelOption? { models.first { Self.key($0.provider, $0.model) == chosen } }

    private var trimmed: String { goal.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? {
        if trimmed.isEmpty { return "Describe a goal to continue." }
        if trimmed.count > 1_000 { return "Use 1,000 characters or fewer." }
        return chosenModel == nil ? "Choose an AI model to continue." : saveProblem
    }

    private func loadModels() async {
        models = await SentinelModelOption.available()
        if let choice = try? SentinelModelChoiceStore().load() { chosen = Self.key(choice.provider, choice.model) }
    }

    private func choose(_ key: String) {
        guard let option = models.first(where: { Self.key($0.provider, $0.model) == key }) else { return }
        do {
            try SentinelModelChoiceStore().save(SentinelModelChoice(provider: option.provider, model: option.model))
            chosen = key
            saveProblem = nil
        } catch { saveProblem = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Write a playbook with AI")
                .font(theme.displayFont(16, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text("What should it do with your worktrees?")
                .font(theme.bodyFont(12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            TextEditor(text: $goal)
                .font(theme.bodyFont(13))
                .foregroundStyle(theme.textPrimary)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 96)
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))
                .accessibilityLabel(Text("What should it do with your worktrees?"))
            Text("For example: leave everything alone for two weeks, then clear out finished work.")
                .font(theme.bodyFont(12))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("AI model")
                .font(theme.bodyFont(12.5, weight: .medium))
                .foregroundStyle(theme.textPrimary)
            ThemedMenuPicker(
                selection: chosen ?? "",
                options: models.map {
                    ThemedMenuOption(
                        value: Self.key($0.provider, $0.model), label: $0.name,
                        detail: $0.staysOnThisMac ? "On this Mac" : "Cloud")
                },
                fallbackLabel: "Choose a model", minWidth: 220, maxWidth: 280, onSelect: choose)
            Text((chosenModel.map { $0.staysOnThisMac ? "Nothing leaves this Mac. " : "This sends data to a cloud service. " } ?? "")
                + "The model sees folder counts and your goal, not paths or names. Sentinel also uses it to look into unknown folders.")
                .font(theme.bodyFont(12))
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(problem ?? "").font(theme.bodyFont(11.5)).foregroundStyle(theme.textMuted)
                Spacer()
                SecondaryActionButton(title: "Cancel", action: onClose)
                PrimaryActionButton(title: "Write Draft", disabled: problem != nil) { onWrite(trimmed) }
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(theme.canvas)
        .task { await loadModels() }
    }
}
