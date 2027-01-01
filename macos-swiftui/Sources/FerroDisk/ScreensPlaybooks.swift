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
                Text("Written on this Mac by \(draft.model)")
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
                        PlaybookGroupRow(group: group, isOpen: openId == group.id) {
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
        let sorted = group.items.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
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
}

// MARK: - Goal Sheet

private struct PlaybookGoalSheet: View {
    @Environment(\.uiTheme) private var theme
    let onClose: () -> Void
    let onWrite: (String) -> Void

    @State private var goal = ""

    private var trimmed: String { goal.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var problem: String? {
        if trimmed.isEmpty { return "Describe a goal to continue." }
        return trimmed.count > 1_000 ? "Use 1,000 characters or fewer." : nil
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
            Text("An Ollama model on this Mac writes the draft. It sees folder counts and your goal, not paths or names.")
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
    }
}
