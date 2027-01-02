import AppKit
import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
import FerroDiskSentinel
import SwiftUI

// MARK: - Sentinel Pillar Stage (5th Top-Bar Pillar · Zero WebView · Zero Native Picker/Menu/Toggle)

private struct SentinelBuilderSheetContext: Identifiable {
    let id = UUID()
    let initialProfile: SentinelJobProfile?
    let linkedProposal: SentinelLearnedProposal?
}

struct SentinelPillarStageScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    @State private var builderContext: SentinelBuilderSheetContext? = nil
    @State private var showStarterLibrarySheet: Bool = false

    var body: some View {
        VStack(spacing: 14) {
            SentinelMasterProtectionStrip(model: model)

            Group {
                switch model.activeScreen {
                case "sentinel_profiles":
                    JobsView(
                        model: model,
                        describe: {
                            builderContext = SentinelBuilderSheetContext(initialProfile: nil, linkedProposal: nil)
                        },
                        browseStarters: {
                            showStarterLibrarySheet = true
                        },
                        edit: { profile in
                            builderContext = SentinelBuilderSheetContext(initialProfile: profile, linkedProposal: nil)
                        }
                    )
                case "sentinel_proposals":
                    SentinelProposalsTabView(
                        model: model,
                        onCustomizeProposal: { proposal in
                            builderContext = SentinelBuilderSheetContext(
                                initialProfile: proposal.draftProfile,
                                linkedProposal: proposal
                            )
                        }
                    )
                case "sentinel_playbooks":
                    SentinelPlaybooksTabView(session: model.sentinelPlaybooks)
                case "sentinel_activity":
                    SentinelActivityTabView(model: model)
                default:
                    SentinelOverviewTabView(
                        model: model,
                        onOpenProposals: { model.navigate("sentinel_proposals") },
                        onOpenProfiles: { model.navigate("sentinel_profiles") }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(18)
        .sheet(item: $builderContext) { ctx in
            SentinelProfileBuilderSheet(
                model: model,
                initialProfile: ctx.initialProfile,
                linkedProposal: ctx.linkedProposal,
                onClose: { builderContext = nil }
            )
            .environment(\.uiTheme, theme)
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
        .sheet(isPresented: $showStarterLibrarySheet) {
            SentinelStarterLibrarySheet(
                model: model,
                onClose: { showStarterLibrarySheet = false }
            )
            .environment(\.uiTheme, theme)
            .preferredColorScheme(theme.isDark ? .dark : .light)
        }
    }
}

// MARK: - Atoms (Semantic Tags, Steppers & Chip Lists)

struct SentinelStatusTag: View {
    @Environment(\.uiTheme) private var theme
    let label: String
    let tone: StatusTone

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(theme.tint(tone))
                .frame(width: 6, height: 6)
            Text(label)
                .font(theme.bodyFont(11, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                .fill(theme.soft(tone))
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                .strokeBorder(theme.tint(tone).opacity(theme.isHighContrast ? 0.9 : 0.35), lineWidth: 1)
        )
    }
}

private struct SentinelCategoryTag: View {
    @Environment(\.uiTheme) private var theme
    let label: String

    var body: some View {
        Text(label)
            .font(theme.monoFont(10.5))
            .foregroundStyle(theme.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                    .fill(theme.isDark ? theme.canvas : theme.elevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                    .strokeBorder(theme.panelBorder, lineWidth: 1)
            )
    }
}

struct SentinelNumericStepperControl: View {
    @Environment(\.uiTheme) private var theme
    let valueText: String
    let canDecrement: Bool
    let canIncrement: Bool
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onDecrement) {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(canDecrement ? theme.textPrimary : theme.textMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.wholeArea)
            .allowsHitTesting(canDecrement)

            Rectangle().fill(theme.panelBorder).frame(width: 1, height: 18)

            Text(valueText)
                .font(theme.monoFont(12, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .frame(minWidth: 74)
                .padding(.horizontal, 10)

            Rectangle().fill(theme.panelBorder).frame(width: 1, height: 18)

            Button(action: onIncrement) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(canIncrement ? theme.textPrimary : theme.textMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.wholeArea)
            .allowsHitTesting(canIncrement)
        }
        .background(
            RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
                .fill(theme.isDark ? theme.canvas : theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
                .strokeBorder(theme.controlBorder, lineWidth: theme.isHighContrast ? 1.5 : 1)
        )
    }
}

struct SentinelChipListControl: View {
    @Environment(\.uiTheme) private var theme
    let items: [String]
    let placeholder: String
    let onUpdate: ([String]) -> Void

    @State private var draftInput: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceSm) {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, chip in
                        HStack(spacing: theme.spaceSm) {
                            Text(chip)
                                .font(theme.monoFont(11.5))
                                .foregroundStyle(theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                var next = items
                                next.remove(at: idx)
                                onUpdate(next)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                                    .frame(width: 18, height: 18)
                            }
                            .buttonStyle(.wholeArea)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                .fill(theme.elevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                .strokeBorder(theme.panelBorder, lineWidth: 1)
                        )
                    }
                }
            }

            HStack(spacing: theme.spaceSm) {
                TextField(placeholder, text: $draftInput)
                    .textFieldStyle(.plain)
                    .font(theme.monoFont(12))
                    .foregroundStyle(theme.textPrimary)
                    .onSubmit { appendChip() }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .clickToType()
                    .inputChrome()

                SecondaryActionButton(
                    title: "Add",
                    icon: "plus",
                    disabled: draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    appendChip()
                }
            }
        }
    }

    private func appendChip() {
        let trimmed = draftInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !items.contains(trimmed) {
            onUpdate(items + [trimmed])
        }
        draftInput = ""
    }
}

// MARK: - Organism: Master Protection Strip

private struct SentinelMasterProtectionStrip: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    private static let globalModeOptions: [ThemedMenuOption<SentinelGlobalMode>] = [
        ThemedMenuOption(value: .observeOnly, label: "Observe & Alert"),
        ThemedMenuOption(value: .autoTrash, label: "Auto-Trash Safe"),
        ThemedMenuOption(value: .guardedReclaim, label: "Guarded Reclaim"),
    ]

    private var statusTone: StatusTone {
        guard model.sentinelPage.ready(.service), model.sentinelConfig.isEnabled else { return .neutral }
        guard model.sentinelPage.ready(.daemon), let daemon = model.sentinelDaemonStatus else { return .warning }
        return daemon.isEnabled && daemon.pausedReason == nil && model.sentinelServiceStatus != .requiresApproval
            ? .success : .warning
    }

    var body: some View {
        SurfacePanel(elevated: false, highlighted: model.sentinelConfig.isEnabled, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    HStack(spacing: 10) {
                        if model.sentinelPage.hasValue(.service) {
                            ThemedSwitch(
                                isOn: model.sentinelConfig.isEnabled,
                                accessibilityLabel: "Enable FerroDisk Sentinel"
                            ) {
                                model.setSentinelEnabled(!model.sentinelConfig.isEnabled)
                            }
                            .disabled(!model.sentinelCanEdit)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: theme.spaceSm) {
                                Text("Sentinel")
                                    .font(theme.displayFont(15, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                SentinelStatusTag(
                                    label: model.sentinelProtectionLabel,
                                    tone: statusTone
                                )
                            }
                            Text("\(model.sentinelDaemonStatusLine)\(model.sentinelDaemonStatusLine.hasSuffix("…") ? "" : ".") \(model.sentinelConfig.globalMode.effect)")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 12)

                    if model.sentinelPage.hasValue(.service) {
                        ThemedSegmentedControl(
                            selection: model.sentinelConfig.globalMode, options: Self.globalModeOptions
                        ) { nextMode in
                            model.setSentinelGlobalMode(nextMode)
                        }
                        .disabled(!model.sentinelCanEdit)
                    }

                    if model.sentinelPage.failed.contains(.service) {
                        SecondaryActionButton(title: "Retry", icon: "arrow.clockwise", disabled: model.isSentinelRefreshing) {
                            model.refreshSentinelState()
                        }
                    }
                }

                // Inline permission/approval guidance when applicable (zero silent dead state)
                if model.sentinelPage.ready(.service) && model.sentinelConfig.isEnabled && model.sentinelServiceStatus == .requiresApproval {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.warning)
                        Text("Sentinel can’t start yet. Allow FerroDisk under Login Items in System Settings.")
                            .font(theme.bodyFont(12))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        SecondaryActionButton(title: "Open Login Items", icon: "gearshape") {
                            model.openSentinelLoginItemsSettings()
                        }
                    }
                    .padding(.top, 2)
                } else if !model.fullDiskAccessGranted {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.warning)
                        Text("FerroDisk has no Full Disk Access, so it can’t see some caches.")
                            .font(theme.bodyFont(12))
                            .foregroundStyle(theme.textSecondary)
                        Spacer()
                        SecondaryActionButton(title: "Grant Full Disk Access", icon: "hand.raised") {
                            model.openFullDiskAccessSettings()
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }
}

// MARK: - Sub-Tab 1: Overview

private struct SentinelOverviewTabView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let onOpenProposals: () -> Void
    let onOpenProfiles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(spacing: theme.spaceMd) {
                Text("What fills this disk").font(theme.displayFont(16, weight: .bold)).foregroundStyle(theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let space = model.sentinelHeadroom {
                    Text("\(model.formatBytes(space.availableBytes)) free of \(model.formatBytes(space.totalBytes))")
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(space.tier == .healthy ? theme.textSecondary : theme.warning)
                }
                Spacer()
                if model.sentinelPage.ready(.proposals), model.sentinelPendingProposalCount > 0 {
                    SecondaryActionButton(title: "Review suggestions (\(model.sentinelPendingProposalCount))", action: onOpenProposals)
                }
                SecondaryActionButton(
                    title: model.isSentinelRefreshing ? "Measuring…" : "Measure again", disabled: model.isSentinelRefreshing,
                    action: model.refreshSentinelState)
            }
            if !model.sentinelAnomalies.isEmpty { growth }
            RecipesView(
                rows: model.recipeRows, note: model.sentinelPage.note(.recipes), isIndexComplete: model.isIndexComplete, canEdit: model.sentinelCanEdit,
                allow: model.allowRecipe, stop: model.stopRecipe, reveal: model.revealSentinelPathInFinder)
            if let rejected = model.sentinelRecipes?.rejectedFiles, rejected > 0 {
                Text("\(rejected == 1 ? "One recipe file has" : "\(rejected) recipe files have") a mistake, so Sentinel ignores \(rejected == 1 ? "it" : "them").")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.warning)
            }
        }
    }

    private var growth: some View {
        SurfacePanel(padding: theme.spaceMd) {
            VStack(alignment: .leading, spacing: theme.spaceSm) {
                ForEach(model.sentinelAnomalies.prefix(3)) { item in
                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(item.label) is growing fast").font(theme.bodyFont(13, weight: .semibold)).foregroundStyle(theme.warning)
                            Text(item.summary).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary).lineLimit(1)
                        }
                        .help(item.path)
                        Spacer()
                        SecondaryActionButton(title: "Ask AI why") { model.investigateAnomalyWithAi(item) }
                    }
                }
            }
        }
    }
}

/// What the profiles would do now. Nothing is changed.
// MARK: - Sub-Tab 3: Proposals (Mandatory Approval Gate)

private struct SentinelProposalsTabView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let onCustomizeProposal: (SentinelLearnedProposal) -> Void

    private var pendingProposals: [SentinelLearnedProposal] {
        model.sentinelProposals.filter { $0.state == .pendingApproval }
    }

    private var resolvedProposals: [SentinelLearnedProposal] {
        model.sentinelProposals.filter { $0.state != .pendingApproval }
    }

    var body: some View {
        VStack(spacing: theme.spaceMd) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Suggested jobs")
                        .font(theme.displayFont(14.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("FerroDisk suggests a job when the same thing keeps filling the disk. Nothing starts until you accept it.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(
                    title: model.isSentinelScanningProposals ? "Looking…" : "Look for suggestions",
                    icon: "wand.and.stars",
                    disabled: model.isSentinelScanningProposals || !model.sentinelCanEdit || !model.sentinelPage.ready(.proposals)
                ) {
                    model.scanForSentinelProposals()
                }
            }

            if let note = model.sentinelPage.note(.proposals) {
                Text(note)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.sentinelPage.hasValue(.proposals) {
                Spacer(minLength: 0)
            } else if pendingProposals.isEmpty && resolvedProposals.isEmpty {
                SurfacePanel(padding: theme.spaceXl) {
                    VStack(spacing: 6) {
                        Text("No suggestions")
                            .font(theme.displayFont(14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("A suggestion appears when a folder keeps growing, fills up with files, or when you clean the same place again and again.")
                            .font(theme.bodyFont(12.5))
                            .foregroundStyle(theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(pendingProposals) { proposal in
                            SentinelProposalCard(
                                proposal: proposal,
                                model: model,
                                onApprove: { model.approveSentinelProposal(proposal) },
                                onCustomize: { onCustomizeProposal(proposal) },
                                onDismiss: { markKeep in model.dismissSentinelProposal(proposal, markKeep: markKeep) }
                            )
                            .disabled(!model.sentinelCanEdit || !model.sentinelPage.ready(.proposals))
                        }

                        if !resolvedProposals.isEmpty {
                            HStack {
                                Text("Answered  \(resolvedProposals.count)")
                                    .font(theme.bodyFont(12, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                            }
                            .padding(.top, theme.spaceSm)

                            ForEach(resolvedProposals.prefix(15)) { proposal in
                                SurfacePanel(padding: theme.spaceMd) {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(proposal.draftProfile.name)
                                                .font(theme.bodyFont(13, weight: .medium))
                                                .foregroundStyle(theme.textSecondary)
                                            Text(proposal.evidence.summary)
                                                .font(theme.bodyFont(11.5))
                                                .foregroundStyle(theme.textMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        SentinelStatusTag(
                                            label: proposal.state == .approved ? "Accepted" : "Declined",
                                            tone: proposal.state == .approved ? .success : .neutral
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SentinelProposalCard: View {
    @Environment(\.uiTheme) private var theme
    let proposal: SentinelLearnedProposal
    let model: FerroAppModel
    let onApprove: () -> Void
    let onCustomize: () -> Void
    let onDismiss: (Bool) -> Void

    var body: some View {
        SurfacePanel(elevated: true, highlighted: true, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: theme.spaceSm) {
                    Text(proposal.draftProfile.name)
                        .font(theme.displayFont(14.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    SentinelCategoryTag(label: proposal.evidence.kind.displayLabel)
                    Spacer()
                    Text("Starts in Observe & Alert")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                }

                Text(proposal.evidence.summary)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)

                if let glob = proposal.draftProfile.triggers.first?.pathGlob {
                    Text(glob)
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                }

                HStack(spacing: theme.spaceMd) {
                    Text("It would find \(proposal.previewMatchCount) \(proposal.previewMatchCount == 1 ? "item" : "items") now, \(model.formatBytes(proposal.previewBytes))." + (proposal.previewBlockedCount == 0 ? "" : " \(proposal.previewBlockedCount) left alone by the safety checks."))
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    SecondaryActionButton(title: "Accept", icon: "checkmark.circle") {
                        onApprove()
                    }
                    SecondaryActionButton(title: "Change it first", icon: "slider.horizontal.3") {
                        onCustomize()
                    }
                    SecondaryActionButton(title: "Decline and keep the folder", icon: "hand.raised") {
                        onDismiss(true)
                    }
                }
            }
        }
    }
}

// MARK: - Sub-Tab 4: Activity & Skipped / Blocked Dead-Letter Log

private struct SentinelActivityTabView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    @State private var filterCategory: SentinelEventFilterCategory = .all

    private static let filterOptions: [ThemedMenuOption<SentinelEventFilterCategory>] =
        SentinelEventFilterCategory.allCases.map { ThemedMenuOption(value: $0, label: $0.displayLabel) }

    private var visibleEvents: [SentinelEventRecord] {
        SentinelEventLogStore.filterEvents(model.sentinelEvents, category: filterCategory)
    }

    var body: some View {
        VStack(spacing: theme.spaceMd) {
            HStack {
                ThemedSegmentedControl(
                    selection: filterCategory,
                    options: Self.filterOptions
                ) { next in
                    filterCategory = next
                }
                Spacer()
                if model.sentinelPage.ready(.events) {
                    Text("\(visibleEvents.count) \(visibleEvents.count == 1 ? "entry" : "entries")")
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textMuted)
                }
                SecondaryActionButton(title: "Refresh", icon: "arrow.clockwise", disabled: model.isSentinelRefreshing) {
                    model.refreshSentinelState()
                }
            }

            if let note = model.sentinelPage.note(.events) {
                Text(note)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.sentinelPage.hasValue(.events) {
                Spacer(minLength: 0)
            } else if visibleEvents.isEmpty {
                SurfacePanel(padding: theme.spaceXl) {
                    Text("Nothing here yet. To see what your jobs would do, go to Jobs and select Try without changes.")
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: theme.spaceSm) {
                        ForEach(visibleEvents) { event in
                            SentinelEventRowCard(event: event, model: model)
                        }
                    }
                }
            }
        }
    }
}

private struct SentinelEventRowCard: View {
    @Environment(\.uiTheme) private var theme
    let event: SentinelEventRecord
    let model: FerroAppModel

    private var shown: SentinelEventPresentation { SentinelEventPresentation(event, jobs: model.sentinelProfiles) }

    var body: some View {
        SurfacePanel(padding: theme.spaceMd) {
            HStack(spacing: theme.spaceMd) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: theme.spaceSm) {
                        SentinelStatusTag(label: shown.label, tone: shown.tone)
                        Text(shown.source)
                            .font(theme.bodyFont(13, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Spacer()
                        if event.bytes > 0 {
                            Text(model.formatBytes(event.bytes))
                                .font(theme.monoFont(11.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                        }
                        Text(event.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(theme.monoFont(10.5))
                            .foregroundStyle(theme.textMuted)
                    }

                    Text((event.path as NSString).abbreviatingWithTildeInPath)
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(event.detail)
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textSecondary)
                }

                VStack(spacing: 6) {
                    if shown.isInTrash {
                        SecondaryActionButton(title: "Show in Trash", icon: "folder") {
                            model.revealSentinelPathInFinder(event.path)
                        }
                    }
                    if !event.path.isEmpty, event.path.hasPrefix("/") {
                        SecondaryActionButton(title: "Keep this", icon: "hand.raised") {
                            model.markSentinelPathKeep(event.path)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Job editor

private struct SentinelProfileBuilderSheet: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let initialProfile: SentinelJobProfile?
    let linkedProposal: SentinelLearnedProposal?
    let onClose: () -> Void

    @State private var promptText: String = ""
    @State private var session: SentinelDraftEditorSession? = nil
    @State private var editableToml: String = ""
    @State private var showRawToml: Bool = false
    @State private var validationError: String? = nil
    @State private var isGenerating: Bool = false
    @State private var isPreviewing: Bool = false
    @State private var previewSummary: SentinelSimulationSummary? = nil
    @State private var previewTask: Task<Void, Never>? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Sheet Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(linkedProposal != nil ? "Change the suggestion first" : (initialProfile != nil ? "Edit the job" : "Describe a new job"))
                        .font(theme.displayFont(16, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Say what to watch, then check what the job would find.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
            }
            .padding(theme.spaceLg)
            .background(theme.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.panelBorder).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Prompt / Iterative Refinement Card
                    SurfacePanel(padding: 14) {
                        VStack(alignment: .leading, spacing: theme.spaceSm) {
                            Text(session == nil ? "What should it watch?" : "Change it with AI")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)

                            HStack(spacing: theme.spaceSm) {
                                TextField(
                                    session == nil ? "Tell me when my caches get large" : "Leave out files newer than a week",
                                    text: $promptText
                                )
                                .textFieldStyle(.plain)
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textPrimary)
                                .onSubmit { runAiGeneration() }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .clickToType()
                                .inputChrome()

                                SecondaryActionButton(
                                    title: isGenerating ? "Building…" : (session == nil ? "Write the job" : "Change it"),
                                    icon: "sparkles",
                                    disabled: isGenerating || promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ) {
                                    runAiGeneration()
                                }
                            }

                            if let s = session, !s.rationale.isEmpty {
                                Text("\(s.rationale) (\(s.providerUsed))")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textSecondary)
                            }
                            if let s = session, !s.warnings.isEmpty {
                                ForEach(s.warnings, id: \.self) { warn in
                                    Text(warn)
                                        .font(theme.bodyFont(11.5))
                                        .foregroundStyle(theme.warning)
                                }
                            }
                        }
                    }

                    // Reserved inline validation slot
                    if let err = validationError {
                        HStack(spacing: theme.spaceSm) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(theme.danger)
                            Text(err)
                                .font(theme.bodyFont(12))
                                .foregroundStyle(theme.textPrimary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.soft(.danger)))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.danger.opacity(0.4), lineWidth: 1))
                    }

                    if let current = session {
                        // 2. Identity Fields (Persistent Labels)
                        SurfacePanel(padding: 14) {
                            HStack(spacing: theme.spaceMd) {
                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    Text("Name")
                                        .font(theme.bodyFont(11.5, weight: .semibold))
                                        .foregroundStyle(theme.textSecondary)
                                    TextField("Profile display name…", text: Binding(
                                        get: { current.profile.name },
                                        set: { newName in
                                            updateSession { try $0.applyMetadata(name: newName) }
                                        }
                                    ))
                                    .textFieldStyle(.plain)
                                    .font(theme.bodyFont(12.5))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .clickToType()
                                    .inputChrome()
                                }

                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    Text("File name")
                                        .font(theme.bodyFont(11.5, weight: .semibold))
                                        .foregroundStyle(theme.textSecondary)
                                    TextField("lowercase-profile-id…", text: Binding(
                                        get: { current.profile.id },
                                        set: { newId in
                                            updateSession { try $0.applyMetadata(id: newId) }
                                        }
                                    ))
                                    .textFieldStyle(.plain)
                                    .font(theme.monoFont(12))
                                    .foregroundStyle(theme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .clickToType()
                                    .inputChrome()
                                }
                            }
                        }

                        // 3. Dynamically Rendered Typed config_ui Controls
                        SurfacePanel(padding: 14) {
                            VStack(alignment: .leading, spacing: theme.spaceMd) {
                                HStack {
                                    Text("Settings")
                                        .font(theme.displayFont(14, weight: .bold))
                                        .foregroundStyle(theme.textPrimary)
                                }

                                ForEach(current.profile.configUi) { field in
                                    SentinelDynamicConfigFieldRow(
                                        field: field,
                                        profile: current.profile,
                                        isHighlighted: current.changedKeyPaths.contains(field.keyPath)
                                    ) { newValue in
                                        updateSession { try $0.applyFieldValue(newValue, at: field.keyPath) }
                                    }
                                }
                            }
                        }

                        // 4. What it would find
                        SurfacePanel(elevated: true, padding: 14) {
                            VStack(alignment: .leading, spacing: theme.spaceSm) {
                                HStack {
                                    Text("What it would find now")
                                        .font(theme.displayFont(13.5, weight: .bold))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer()
                                    if isPreviewing {
                                        ProgressView().controlSize(.small)
                                    }
                                    SecondaryActionButton(title: "Check again", icon: "arrow.clockwise", disabled: isPreviewing) {
                                        schedulePreview()
                                    }
                                }

                                if let preview = previewSummary {
                                    Text("\(preview.outcome.matched.count) matching item\(preview.outcome.matched.count == 1 ? "" : "s") · \(model.formatBytes(preview.outcome.totalMatchedBytes)) · \(preview.outcome.deadLetters.count) blocked by safety gates")
                                        .font(theme.monoFont(11.5))
                                        .foregroundStyle(theme.textPrimary)

                                    ForEach(preview.outcome.matched.prefix(8)) { match in
                                        HStack(spacing: theme.spaceSm) {
                                            Text(match.path)
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(theme.textSecondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Text(model.formatBytes(match.bytes))
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(theme.textPrimary)
                                        }
                                    }

                                    ForEach(preview.outcome.deadLetters.prefix(4)) { dl in
                                        HStack(spacing: 6) {
                                            Text("Left alone:")
                                                .font(theme.monoFont(10.5, weight: .semibold))
                                                .foregroundStyle(theme.warning)
                                            Text("\(dl.path) — \(dl.reason)")
                                                .font(theme.monoFont(10.5))
                                                .foregroundStyle(theme.textMuted)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                    }
                                } else {
                                    Text("Change a setting to see which files it would find.")
                                        .font(theme.bodyFont(12))
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                        }

                        // 5. Collapsible Raw TOML Two-Way Disclosure
                        SurfacePanel(padding: 14) {
                            VStack(alignment: .leading, spacing: theme.spaceSm) {
                                HStack {
                                    Button {
                                        showRawToml.toggle()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: showRawToml ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(theme.textSecondary)
                                            Text("Edit as a file (TOML)")
                                                .font(theme.bodyFont(12.5, weight: .semibold))
                                                .foregroundStyle(theme.textPrimary)
                                        }
                                    }
                                    .buttonStyle(.wholeArea)
                                    Spacer()
                                    if showRawToml {
                                        SecondaryActionButton(title: "Apply TOML", icon: "checkmark") {
                                            applyEditedToml()
                                        }
                                    }
                                }

                                if showRawToml {
                                    TextEditor(text: $editableToml)
                                        .font(theme.monoFont(11.5))
                                        .scrollContentBackground(.hidden)
                                        .foregroundStyle(theme.terminalFg)
                                        .frame(minHeight: 190)
                                        .padding(theme.spaceSm)
                                        .inputChrome(fill: theme.terminalBg, border: theme.panelBorder)
                                }
                            }
                        }
                    }
                }
                .padding(theme.spaceLg)
            }

            // Sheet Footer (Single Primary CTA)
            HStack {
                if let current = session {
                    Text("Mode: \(current.profile.mode.displayLabel)")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                } else {
                    Text("Say what to watch, and a draft appears here.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(title: "Cancel") {
                    previewTask?.cancel()
                    onClose()
                }
                PrimaryActionButton(
                    title: linkedProposal != nil ? "Accept and save" : "Save job",
                    icon: "checkmark.shield",
                    disabled: session == nil || validationError != nil
                ) {
                    saveAndClose()
                }
            }
            .padding(theme.spaceLg)
            .background(theme.surface)
            .overlay(alignment: .top) {
                Rectangle().fill(theme.panelBorder).frame(height: 1)
            }
        }
        .frame(width: 780, height: 680)
        .background(theme.canvas)
        .onAppear {
            if let initialProfile, session == nil {
                if let created = try? SentinelDraftEditorSession(profile: initialProfile) {
                    session = created
                    editableToml = created.tomlText
                    schedulePreview()
                }
            }
        }
    }

    private func runAiGeneration() {
        let prompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        isGenerating = true
        validationError = nil
        let builder = model.makeSentinelGenUiBuilder()
        let baseProfile = session?.profile

        Task {
            do {
                let draft = try await builder.generate(prompt: prompt, baseProfile: baseProfile)
                if var existing = session {
                    try existing.applyDraft(draft)
                    session = existing
                    editableToml = existing.tomlText
                } else {
                    let created = try SentinelDraftEditorSession(
                        profile: draft.profile,
                        rationale: draft.rationale,
                        changedKeyPaths: draft.changedKeyPaths,
                        providerUsed: draft.providerUsed,
                        warnings: draft.warnings
                    )
                    session = created
                    editableToml = created.tomlText
                }
                promptText = ""
                isGenerating = false
                schedulePreview()
            } catch {
                validationError = error.localizedDescription
                isGenerating = false
            }
        }
    }

    private func updateSession(_ mutate: (inout SentinelDraftEditorSession) throws -> Void) {
        guard var current = session else { return }
        do {
            try mutate(&current)
            session = current
            editableToml = current.tomlText
            validationError = nil
            schedulePreview()
        } catch {
            validationError = error.localizedDescription
        }
    }

    private func applyEditedToml() {
        guard var current = session else { return }
        do {
            try current.applyRawToml(editableToml)
            session = current
            validationError = nil
            schedulePreview()
        } catch {
            validationError = error.localizedDescription
        }
    }

    private func schedulePreview() {
        previewTask?.cancel()
        guard let snapshot = session else { return }
        let mode = model.sentinelConfig.globalMode
        isPreviewing = true
        previewTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let summary = await snapshot.runPreview(globalMode: mode)
            guard !Task.isCancelled else { return }
            previewSummary = summary
            isPreviewing = false
        }
    }

    private func saveAndClose() {
        guard let current = session else { return }
        if let proposal = linkedProposal {
            model.approveSentinelProposal(proposal, overrideProfile: current.profile)
        } else {
            model.saveSentinelProfile(current.profile)
        }
        previewTask?.cancel()
        onClose()
    }
}

// MARK: - Molecule: Dynamic Native Control Renderer for config_ui Fields

private struct SentinelDynamicConfigFieldRow: View {
    @Environment(\.uiTheme) private var theme
    let field: SentinelConfigField
    let profile: SentinelJobProfile
    let isHighlighted: Bool
    let onChange: (SentinelGenUiValue) -> Void

    private var currentValue: SentinelGenUiValue? {
        SentinelProfileKeyPathBinder.readValue(keyPath: field.keyPath, from: profile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: theme.spaceSm) {
                Text(field.label)
                    .font(theme.bodyFont(12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                if isHighlighted {
                    SentinelStatusTag(label: "Updated", tone: .accent)
                }
            }

            controlBody

            if let help = field.helpText, !help.isEmpty {
                Text(help)
                    .font(theme.bodyFont(11.5))
                    .foregroundStyle(isHighlighted ? theme.textSecondary : theme.textMuted)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .fill(isHighlighted ? theme.soft(.accent) : (theme.isDark ? theme.canvas : theme.elevated.opacity(0.45)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .strokeBorder(isHighlighted ? theme.accent.opacity(0.65) : theme.panelBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var controlBody: some View {
        switch field.control {
        case .toggle:
            let boolVal: Bool = {
                if case .bool(let b) = currentValue { return b }
                return false
            }()
            HStack {
                ThemedSwitch(isOn: boolVal, accessibilityLabel: field.label) {
                    onChange(.bool(!boolVal))
                }
                Text(boolVal ? "Enabled" : "Disabled")
                    .font(theme.bodyFont(12))
                    .foregroundStyle(theme.textSecondary)
                Spacer()
            }

        case .segmented:
            let rawSelected: String = {
                if case .string(let s) = currentValue { return s }
                return SentinelConfigFieldFormatter.defaultOptions(for: field).first ?? ""
            }()
            let options = SentinelConfigFieldFormatter.defaultOptions(for: field).map { raw in
                ThemedMenuOption(
                    value: raw,
                    label: SentinelConfigFieldFormatter.displayLabel(forRawValue: raw, keyPath: field.keyPath)
                )
            }
            ThemedSegmentedControl(selection: rawSelected, options: options) { chosen in
                onChange(.string(chosen))
            }

        case .enumPicker:
            let rawSelected: String = {
                if case .string(let s) = currentValue { return s }
                return SentinelConfigFieldFormatter.defaultOptions(for: field).first ?? ""
            }()
            let options = SentinelConfigFieldFormatter.defaultOptions(for: field).map { raw in
                ThemedMenuOption(
                    value: raw,
                    label: SentinelConfigFieldFormatter.displayLabel(forRawValue: raw, keyPath: field.keyPath)
                )
            }
            ThemedMenuPicker(
                selection: rawSelected,
                options: options,
                minWidth: 200
            ) { chosen in
                onChange(.string(chosen))
            }

        case .stepper:
            stepperControl

        case .byteSizeInput:
            byteSizeControl

        case .chipList, .pathGlobList:
            chipOrPathGlobControl
        }
    }

    private var stepperControl: some View {
        let isDouble = field.keyPath.hasSuffix("headroom_below_percent")
        let minVal = field.minValue ?? 0
        let maxVal = field.maxValue ?? 100_000
        let stepVal = field.step ?? (isDouble ? 1.0 : 12.0)

        if isDouble {
            let cur: Double = {
                if case .double(let d) = currentValue { return d }
                return 15.0
            }()
            return AnyView(
                SentinelNumericStepperControl(
                    valueText: "\(Int(cur.rounded()))%",
                    canDecrement: cur - stepVal >= minVal,
                    canIncrement: cur + stepVal <= maxVal,
                    onDecrement: { onChange(.double(max(minVal, cur - stepVal))) },
                    onIncrement: { onChange(.double(min(maxVal, cur + stepVal))) }
                )
            )
        } else {
            let cur: Int64 = {
                if case .int(let i) = currentValue { return i }
                return 0
            }()
            let stepInt = max(1, Int64(stepVal.rounded()))
            let unitSuffix = field.keyPath.contains("hours") ? "h" : (field.keyPath.contains("minutes") ? "m" : "")
            return AnyView(
                SentinelNumericStepperControl(
                    valueText: "\(cur)\(unitSuffix)",
                    canDecrement: Double(cur - stepInt) >= minVal,
                    canIncrement: Double(cur + stepInt) <= maxVal,
                    onDecrement: { onChange(.int(max(Int64(minVal), cur - stepInt))) },
                    onIncrement: { onChange(.int(min(Int64(maxVal), cur + stepInt))) }
                )
            )
        }
    }

    private var byteSizeControl: some View {
        let isBudgetBytes = field.keyPath == "budget.max_bytes_per_run"
        if isBudgetBytes {
            let curBytes: Int64 = {
                if case .int(let i) = currentValue { return i }
                return SentinelBudget.defaultMaxBytes
            }()
            let stepBytes: Int64 = 1_073_741_824 // 1 GiB
            return AnyView(
                HStack(spacing: 10) {
                    SentinelNumericStepperControl(
                        valueText: SentinelConfigFieldFormatter.formatBytes(curBytes),
                        canDecrement: curBytes > stepBytes,
                        canIncrement: curBytes < 268_435_456_000,
                        onDecrement: { onChange(.int(max(stepBytes, curBytes - stepBytes))) },
                        onIncrement: { onChange(.int(curBytes + stepBytes)) }
                    )
                    Text("Per-run safety cap")
                        .font(theme.bodyFont(11.5))
                        .foregroundStyle(theme.textMuted)
                }
            )
        } else {
            let curMB: Int64 = {
                if case .int(let i) = currentValue { return i }
                return 1024
            }()
            let minMB = Int64(field.minValue ?? 64)
            let maxMB = Int64(field.maxValue ?? 524_288)
            let stepMB = max(64, Int64(field.step ?? 512))
            return AnyView(
                HStack(spacing: 10) {
                    SentinelNumericStepperControl(
                        valueText: SentinelConfigFieldFormatter.formatMegabytes(curMB),
                        canDecrement: curMB - stepMB >= minMB,
                        canIncrement: curMB + stepMB <= maxMB,
                        onDecrement: { onChange(.int(max(minMB, curMB - stepMB))) },
                        onIncrement: { onChange(.int(min(maxMB, curMB + stepMB))) }
                    )
                    Text("\(curMB) MiB")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                }
            )
        }
    }

    @ViewBuilder
    private var chipOrPathGlobControl: some View {
        if case .stringList(let list) = currentValue {
            SentinelChipListControl(
                items: list,
                placeholder: "Add path glob pattern…"
            ) { updated in
                onChange(.stringList(updated))
            }
        } else {
            let single: String = {
                if case .string(let s) = currentValue { return s }
                return ""
            }()
            SentinelChipListControl(
                items: single.isEmpty ? [] : [single],
                placeholder: "Enter target path glob…"
            ) { updated in
                onChange(.string(updated.last ?? ""))
            }
        }
    }
}

// MARK: - Organism: Starter Profile Library Sheet

private struct SentinelStarterLibrarySheet: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let onClose: () -> Void

    private var starterProfiles: [SentinelJobProfile] {
        guard let dir = model.sentinelProfileStore.bundledDirectory else {
            return model.sentinelProfiles.filter { $0.origin == .bundled }
        }
        let isolatedStore = SentinelProfileStore(
            bundledDirectory: dir,
            userDirectory: URL(fileURLWithPath: "/nonexistent-sentinel-user-dir"),
            pluginDirectory: URL(fileURLWithPath: "/nonexistent-sentinel-plugin-dir")
        )
        return isolatedStore.loadAll().profiles
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Example jobs")
                        .font(theme.displayFont(16, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Each one starts in Observe & Alert: it tells you, and changes nothing.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(title: "Close", icon: "xmark", action: onClose)
            }
            .padding(theme.spaceLg)
            .background(theme.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.panelBorder).frame(height: 1)
            }

            if starterProfiles.isEmpty {
                VStack(spacing: theme.spaceSm) {
                    Text("The example jobs are missing")
                        .font(theme.displayFont(14, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Install FerroDisk again to get them back.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(starterProfiles) { starter in
                            SurfacePanel(padding: 14) {
                                HStack(spacing: theme.spaceMd) {
                                    VStack(alignment: .leading, spacing: theme.spaceXs) {
                                        HStack(spacing: theme.spaceSm) {
                                            Text(starter.name)
                                                .font(theme.displayFont(14, weight: .bold))
                                                .foregroundStyle(theme.textPrimary)
                                            SentinelCategoryTag(label: starter.category.displayLabel)
                                        }
                                        if let desc = starter.description {
                                            Text(desc)
                                                .font(theme.bodyFont(12))
                                                .foregroundStyle(theme.textSecondary)
                                        }
                                        if let glob = starter.triggers.first?.pathGlob {
                                            Text(glob)
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(theme.textMuted)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                    }
                                    Spacer()
                                    SecondaryActionButton(title: "Add", icon: "plus.circle") {
                                        model.cloneStarterProfileToUser(starter)
                                        onClose()
                                    }
                                }
                            }
                        }
                    }
                    .padding(theme.spaceLg)
                }
            }
        }
        .frame(width: 680, height: 540)
        .background(theme.canvas)
    }
}
