import FerroDiskSentinel
import SwiftUI

/// The jobs on the left, and what the selected one watches and may do on the right.
struct JobsView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let describe: () -> Void
    let browseStarters: () -> Void
    let edit: (SentinelJobProfile) -> Void

    @State private var search = ""
    @State private var selected: String?
    @State private var removing: SentinelJobProfile?

    private enum NewJob: Hashable { case describe, starter, file }

    private var canEdit: Bool { model.sentinelCanEdit && model.sentinelPage.ready(.profiles) }

    var body: some View {
        let rows = model.jobRows(matching: search)
        let current = rows.first { $0.id == selected } ?? rows.first
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            toolbar
            if let trial = model.sentinelLastSimulation { trialLine(trial.outcome) }
            ForEach(model.sentinelRejectedFiles, id: \.filePath) { file in
                line("\(URL(fileURLWithPath: file.filePath).lastPathComponent) has a mistake, so Sentinel ignores it: \(file.reason)", theme.warning)
            }
            if let note = model.sentinelPage.note(.profiles) { line(note, theme.textSecondary) }
            if rows.isEmpty {
                if model.sentinelPage.hasValue(.profiles) {
                    SurfacePanel {
                        Text(search.isEmpty ? "There are no jobs yet. Use New job to add one." : "No job matches “\(search)”.")
                            .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    Spacer(minLength: 0)
                }
            } else {
                HStack(alignment: .top, spacing: theme.spaceMd) {
                    list(rows, current: current).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let current {
                        JobDetail(
                            row: current, trial: trial(for: current.id), isTrying: model.isSentinelSimulating, canEdit: canEdit,
                            bytes: model.formatBytes, tryIt: { model.runSentinelSimulation(profileIds: [current.id]) },
                            edit: { edit(current.job) }, duplicate: { model.duplicateSentinelProfile(current.job) },
                            remove: { removing = current.job })
                            .frame(width: theme.sidePanelWidth(380)).frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "this job")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { job in
            Button("Remove the job", role: .destructive) { model.deleteSentinelProfile(job) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This deletes your file for the job. If FerroDisk comes with a job of the same name, that one is used again.")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(theme.iconFont(inline: 11)).foregroundStyle(theme.textSecondary).allowsHitTesting(false)
                TextField("Search jobs…", text: $search).textFieldStyle(.plain).font(theme.bodyFont(12.5)).foregroundStyle(theme.textPrimary)
                    .accessibilityLabel("Search jobs")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(theme.iconFont(inline: 11)).foregroundStyle(theme.textSecondary).frame(width: 18, height: 18)
                    }
                    .buttonStyle(.wholeArea).accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: 260).clickToType().inputChrome(.search, fill: theme.surface)
            Spacer()
            SecondaryActionButton(
                title: model.isSentinelSimulating ? "Trying…" : "Try without changes", disabled: !canEdit || model.isSentinelSimulating
            ) { model.runSentinelSimulation() }
            ThemedMenuPicker<NewJob?>(
                selection: nil,
                options: [
                    ThemedMenuOption(value: .describe, label: "Describe it"),
                    ThemedMenuOption(value: .starter, label: "Start from an example"),
                    ThemedMenuOption(value: .file, label: "Import a file"),
                ],
                fallbackLabel: "New job", disabled: !canEdit
            ) { choice in
                switch choice {
                case .describe: describe()
                case .starter: browseStarters()
                case .file: model.importSentinelProfileFromFile()
                case nil: break
                }
            }
        }
    }

    private func list(_ rows: [JobPresentation], current: JobPresentation?) -> some View {
        SurfacePanel(padding: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    group("On", rows.filter(\.job.enabled), current: current)
                    group("Off", rows.filter { !$0.job.enabled }, current: current)
                }
                .padding(.bottom, theme.spaceSm)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ rows: [JobPresentation], current: JobPresentation?) -> some View {
        if !rows.isEmpty {
            Text("\(title)  \(rows.count)").font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textSecondary)
                .padding(.horizontal, theme.spaceLg).padding(.top, theme.spaceMd).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                StateTheme(isSelected: row.id == current?.id) { _ in
                    JobRow(
                        row: row, isSelected: row.id == current?.id, canEdit: canEdit,
                        toggle: { model.toggleSentinelProfileEnabled(row.job) }, select: { selected = row.id })
                }
            }
        }
    }

    private func trial(for id: String) -> SentinelProfileSimulationBreakdown? {
        model.sentinelLastSimulation?.perProfile.first { $0.profileId == id }
    }

    private func trialLine(_ outcome: SentinelPipelineOutcome) -> some View {
        let found = outcome.matched.count
        let left = outcome.deadLetters.count
        return line(
            (found == 0 ? "Tried: nothing to act on." : "Tried: \(found) \(found == 1 ? "item" : "items"), \(model.formatBytes(outcome.totalMatchedBytes)).")
                + (left == 0 ? "" : " \(left) left alone by the safety checks.") + " Nothing was changed.", theme.textSecondary)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(text).font(theme.bodyFont(12.5)).foregroundStyle(color).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct JobRow: View {
    @Environment(\.uiTheme) private var theme
    let row: JobPresentation
    let isSelected: Bool
    let canEdit: Bool
    let toggle: () -> Void
    let select: () -> Void

    var body: some View {
        HStack(spacing: theme.spaceMd) {
            ThemedSwitch(isOn: row.job.enabled, accessibilityLabel: "Run \(row.job.name)", action: toggle).disabled(!canEdit)
            Button(action: select) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.job.name).font(theme.bodyFont(13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                        Text(row.job.description ?? row.watches.first?.when ?? "").font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: theme.spaceMd)
                    Text(row.power.label).font(theme.bodyFont(12)).foregroundStyle(row.power == .tells ? theme.textSecondary : theme.warning).fixedSize()
                }
                .frame(maxHeight: .infinity)
            }
            .buttonStyle(.wholeArea)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
        .padding(.horizontal, theme.spaceLg)
        .frame(height: theme.controlHeight(50))
        .background(theme.rowFill(isSelected ? theme.elevated : .clear))
        .overlay(alignment: .leading) { if isSelected { Rectangle().fill(theme.selectionMark).frame(width: 3) } }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1).padding(.horizontal, theme.spaceLg) }
    }
}

private extension JobPresentation.Power {
    var label: String {
        switch self {
        case .tells: "Only tells you"
        case .trashes: "Moves to Trash"
        case .deletes: "Deletes for good"
        }
    }
}

private struct JobDetail: View {
    @Environment(\.uiTheme) private var theme
    let row: JobPresentation
    let trial: SentinelProfileSimulationBreakdown?
    let isTrying: Bool
    let canEdit: Bool
    let bytes: (Int64) -> String
    let tryIt: () -> Void
    let edit: () -> Void
    let duplicate: () -> Void
    let remove: () -> Void

    var body: some View {
        SurfacePanel {
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                ScrollView {
                    VStack(alignment: .leading, spacing: theme.spaceLg) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.job.name).heading(17).foregroundStyle(theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let description = row.job.description { sentence(description) }
                        }
                        part("What it does") {
                            sentence(row.does, row.power == .tells ? theme.textSecondary : theme.warning)
                            if let paused = row.paused { sentence(paused) }
                        }
                        part("When it acts") { ForEach(row.watches, id: \.self, content: watch) }
                        if !row.conditions.isEmpty {
                            part("Only if") { ForEach(row.conditions, id: \.self) { sentence($0) } }
                        }
                        part("Limit") { sentence(row.limit) }
                        if let trial {
                            part("Last try") {
                                sentence((trial.matchCount == 0 ? "Nothing to act on." : "\(trial.matchCount) \(trial.matchCount == 1 ? "item" : "items"), \(bytes(trial.totalBytes)).")
                                    + (trial.blockedCount == 0 ? "" : " \(trial.blockedCount) left alone by the safety checks."))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                HStack(spacing: theme.spaceSm) {
                    SecondaryActionButton(title: "Edit", disabled: !canEdit, action: edit)
                    SecondaryActionButton(title: isTrying ? "Trying…" : "Try it", disabled: !canEdit || isTrying, action: tryIt)
                    SecondaryActionButton(title: "Duplicate", disabled: !canEdit, action: duplicate)
                    if row.job.origin != .bundled { SecondaryActionButton(title: "Remove…", disabled: !canEdit, action: remove) }
                }
            }
        }
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func sentence(_ text: String, _ color: Color? = nil) -> some View {
        Text(text).font(theme.bodyFont(13)).foregroundStyle(color ?? theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func watch(_ watch: JobPresentation.Watch) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let path = watch.path {
                Text(path).font(theme.monoFont(12)).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            sentence(watch.when)
        }
        .padding(.bottom, 3)
    }
}
