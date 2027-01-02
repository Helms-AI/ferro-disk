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
                    SentinelProfilesTabView(
                        model: model,
                        onNewWithAi: {
                            builderContext = SentinelBuilderSheetContext(initialProfile: nil, linkedProposal: nil)
                        },
                        onBrowseStarters: {
                            showStarterLibrarySheet = true
                        },
                        onEditProfile: { profile in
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
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(label)
                .font(theme.bodyFont(11, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .fill(tint.opacity(theme.isHighContrast ? 0.24 : 0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .strokeBorder(tint.opacity(theme.isHighContrast ? 0.9 : 0.35), lineWidth: 1)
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
                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                    .fill(theme.isDark ? theme.canvas : theme.elevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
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
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .fill(theme.isDark ? theme.canvas : theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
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
        VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, chip in
                        HStack(spacing: 8) {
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

            HStack(spacing: 8) {
                TextField(placeholder, text: $draftInput)
                    .textFieldStyle(.plain)
                    .font(theme.monoFont(12))
                    .foregroundStyle(theme.textPrimary)
                    .onSubmit { appendChip() }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .clickToType()
                    .background(
                        RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                            .fill(theme.isDark ? theme.canvas : theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                            .strokeBorder(theme.controlBorder, lineWidth: 1)
                    )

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

    private var statusTint: Color {
        guard model.sentinelPage.ready(.service), model.sentinelConfig.isEnabled else { return theme.textMuted }
        guard model.sentinelPage.ready(.daemon), let daemon = model.sentinelDaemonStatus else { return theme.warning }
        return daemon.isEnabled && daemon.pausedReason == nil && model.sentinelServiceStatus != .requiresApproval
            ? theme.success : theme.warning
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
                            HStack(spacing: 8) {
                                Text("Sentinel Disk Protector")
                                    .font(theme.displayFont(15, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                SentinelStatusTag(
                                    label: model.sentinelProtectionLabel,
                                    tint: statusTint
                                )
                            }
                            Text(model.sentinelDaemonStatusLine)
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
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
                    } else if model.sentinelCanEdit && model.sentinelPage.ready(.profiles) {
                        PrimaryActionButton(
                            title: model.isSentinelSimulating ? "Simulating…" : "Simulate (Dry-Run)",
                            icon: "play.circle",
                            disabled: model.isSentinelSimulating
                        ) {
                            model.runSentinelSimulation()
                        }
                    }
                }

                // Inline permission/approval guidance when applicable (zero silent dead state)
                if model.sentinelPage.ready(.service) && model.sentinelConfig.isEnabled && model.sentinelServiceStatus == .requiresApproval {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.warning)
                        Text("Approve FerroDisk in macOS Login Items so the background Sentinel daemon can launch automatically.")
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
                        Text("Full Disk Access is limited; some system caches and app containers cannot be observed.")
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

    private var headroomTierTint: Color {
        guard let tier = model.sentinelHeadroom?.tier else { return theme.textMuted }
        switch tier {
        case .healthy: return theme.success
        case .warning: return theme.warning
        case .critical, .emergency: return theme.danger
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Row 1: Headroom Bar + Quick Summary Metrics
                HStack(alignment: .top, spacing: 12) {
                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Disk Headroom")
                                    .font(theme.displayFont(14.5, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                Spacer()
                                if let headroom = model.sentinelHeadroom, model.sentinelPage.ready(.headroom) {
                                    SentinelStatusTag(label: headroom.tier.displayLabel, tint: headroomTierTint)
                                }
                            }
                            if let note = model.sentinelPage.note(.headroom) {
                                Text(note).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                            }
                            if let headroom = model.sentinelHeadroom {
                                let used = max(0, headroom.totalBytes - headroom.availableBytes)
                                Text("\(headroom.volumeName) · \(headroom.mountPoint)")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(theme.meterTrack)
                                    ProportionalBarShape(fraction: 1 - headroom.freePercent / 100, minWidth: 6, cornerRadius: 4)
                                        .fill(model.sentinelPage.ready(.headroom) ? headroomTierTint : theme.textMuted)
                                }
                                .frame(height: 10)
                                HStack {
                                    Text("\(model.formatBytes(headroom.availableBytes)) free (\(String(format: "%.1f%%", headroom.freePercent)))")
                                        .font(theme.numericFont(13, weight: .semibold))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer()
                                    Text("Used \(model.formatBytes(used)) of \(model.formatBytes(headroom.totalBytes))")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                        }
                    }

                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Protection Coverage")
                                    .font(theme.displayFont(14.5, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                Spacer()
                                SecondaryActionButton(title: "Manage Profiles", icon: "slider.horizontal.3") {
                                    onOpenProfiles()
                                }
                            }

                            let enabledCount = model.sentinelProfiles.filter(\.enabled).count
                            HStack(spacing: 18) {
                                metricBlock(
                                    value: model.sentinelPage.ready(.profiles) ? "\(enabledCount) / \(model.sentinelProfiles.count)" : "—",
                                    label: "Active Profiles"
                                )
                                metricBlock(
                                    value: model.sentinelPage.ready(.proposals) ? "\(model.sentinelPendingProposalCount)" : "—",
                                    label: "Pending Proposals"
                                )
                                metricBlock(
                                    value: model.sentinelPage.ready(.anomalies) ? "\(model.sentinelAnomalies.count)" : "—",
                                    label: "Active Anomalies"
                                )
                            }

                            if model.sentinelPage.ready(.service) {
                                Text(model.sentinelConfig.globalMode == .observeOnly
                                    ? "Observe & Alert prevents automatic deletion."
                                    : "Opted-in profiles can use \(model.sentinelConfig.globalMode.displayLabel).")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textMuted)
                            }
                        }
                    }
                }

                // Pending Proposals Callout (only when proposals await explicit user approval)
                if model.sentinelPage.ready(.proposals) && model.sentinelPendingProposalCount > 0 {
                    SurfacePanel(elevated: true, highlighted: true, padding: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(model.sentinelPendingProposalCount) learned proposal\(model.sentinelPendingProposalCount == 1 ? "" : "s") awaiting approval")
                                    .font(theme.bodyFont(13, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Text("Sentinel never activates learned profiles automatically. Review evidence and dry-run impact before enabling.")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textSecondary)
                            }
                            Spacer()
                            SecondaryActionButton(title: "Review Proposals", icon: "checkmark.shield") {
                                onOpenProposals()
                            }
                        }
                    }
                }

                // Latest Dry-Run Simulation Summary (when present)
                if let sim = model.sentinelLastSimulation {
                    SurfacePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Latest Dry-Run Simulation")
                                    .font(theme.displayFont(14, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                Spacer()
                                Text("\(sim.outcome.matched.count) matches · \(model.formatBytes(sim.outcome.totalMatchedBytes)) · \(sim.outcome.deadLetters.count) blocked · \(sim.durationMs) ms")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                            }

                            if sim.perProfile.isEmpty {
                                Text("No enabled profiles matched any on-disk candidates.")
                                    .font(theme.bodyFont(12))
                                    .foregroundStyle(theme.textSecondary)
                            } else {
                                VStack(spacing: 6) {
                                    ForEach(sim.perProfile) { row in
                                        HStack(spacing: 10) {
                                            Text(row.profileName)
                                                .font(theme.bodyFont(12.5, weight: .medium))
                                                .foregroundStyle(theme.textPrimary)
                                            Spacer()
                                            Text("\(row.matchCount) match\(row.matchCount == 1 ? "" : "es") · \(model.formatBytes(row.totalBytes))")
                                                .font(theme.monoFont(11.5))
                                                .foregroundStyle(theme.textSecondary)
                                            if row.blockedCount > 0 {
                                                Text("· \(row.blockedCount) blocked")
                                                    .font(theme.monoFont(11))
                                                    .foregroundStyle(theme.warning)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.6)))
                                    }
                                }
                            }
                        }
                    }
                }

                // Active Growth & Inode Velocity Anomalies
                SurfacePanel(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Growth & Inode Velocity Anomalies")
                                .font(theme.displayFont(14, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            SecondaryActionButton(
                                title: model.isSentinelRefreshing ? "Refreshing…" : "Refresh",
                                icon: "arrow.clockwise",
                                disabled: model.isSentinelRefreshing
                            ) {
                                model.refreshSentinelState()
                            }
                        }

                        if let note = model.sentinelPage.note(.anomalies) {
                            Text("Growth analysis · " + note).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                        }
                        if model.sentinelAnomalies.isEmpty && model.sentinelPage.ready(.anomalies) {
                            Text("No unusual disk growth detected.")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.vertical, 6)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(model.sentinelAnomalies) { anomaly in
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 8) {
                                                Text(anomaly.label)
                                                    .font(theme.bodyFont(13, weight: .semibold))
                                                    .foregroundStyle(theme.textPrimary)
                                                SentinelStatusTag(
                                                    label: anomaly.severity == "critical" ? "Critical" : "Warning",
                                                    tint: anomaly.severity == "critical" ? theme.danger : theme.warning
                                                )
                                            }
                                            Text(anomaly.path)
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(theme.textMuted)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text(anomaly.summary)
                                                .font(theme.bodyFont(12))
                                                .foregroundStyle(theme.textSecondary)
                                        }
                                        Spacer()
                                        SecondaryActionButton(title: "Inspect in AI", icon: "diamond.fill") {
                                            model.investigateAnomalyWithAi(anomaly)
                                        }
                                    }
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.6)))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func metricBlock(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(theme.numericFont(20, weight: .bold))
                .foregroundStyle(theme.textPrimary)
            Text(label)
                .font(theme.bodyFont(11.5))
                .foregroundStyle(theme.textMuted)
        }
    }
}

// MARK: - Sub-Tab 2: Profiles (1-to-Many Pluggable TOML Profiles)

private struct SentinelProfilesTabView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let onNewWithAi: () -> Void
    let onBrowseStarters: () -> Void
    let onEditProfile: (SentinelJobProfile) -> Void

    @State private var searchQuery: String = ""

    private var filteredProfiles: [SentinelJobProfile] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return model.sentinelProfiles }
        return model.sentinelProfiles.filter { p in
            p.name.lowercased().contains(q)
                || p.id.lowercased().contains(q)
                || p.category.displayLabel.lowercased().contains(q)
                || (p.description?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            // Single compact action bar for Profiles
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                        .allowsHitTesting(false)
                    TextField("Filter profiles…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textPrimary)
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.wholeArea)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: 260)
                .clickToType()
                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))

                Spacer()

                SecondaryActionButton(title: "+ New with AI (Gen UI)", icon: "sparkles") {
                    onNewWithAi()
                }
                SecondaryActionButton(title: "+ From Starter", icon: "doc.on.doc") {
                    onBrowseStarters()
                }
                SecondaryActionButton(title: "+ Import TOML", icon: "square.and.arrow.down") {
                    model.importSentinelProfileFromFile()
                }
            }
            .disabled(!model.sentinelCanEdit || !model.sentinelPage.ready(.profiles))

            if !model.sentinelRejectedFiles.isEmpty {
                SurfacePanel(padding: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.sentinelRejectedFiles.count) profile file\(model.sentinelRejectedFiles.count == 1 ? "" : "s") rejected (fail-closed validation)")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.danger)
                        ForEach(model.sentinelRejectedFiles, id: \.filePath) { rej in
                            Text("\(URL(fileURLWithPath: rej.filePath).lastPathComponent): \(rej.reason)")
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
            }

            if let note = model.sentinelPage.note(.profiles) {
                Text("Profiles · " + note)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.sentinelPage.hasValue(.profiles) {
                Spacer(minLength: 0)
            } else if filteredProfiles.isEmpty {
                SurfacePanel(padding: 24) {
                    VStack(spacing: 8) {
                        Text(model.sentinelProfiles.isEmpty ? "No Sentinel job profiles loaded yet" : "No profiles match '\(searchQuery)'")
                            .font(theme.displayFont(14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Create a validated profile in plain English with the Generative UI Builder or enable a Starter template.")
                            .font(theme.bodyFont(12.5))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredProfiles) { profile in
                            SentinelProfileRowCard(
                                profile: profile,
                                globalCeiling: model.sentinelConfig.globalMode,
                                isSimulating: model.isSentinelSimulating,
                                onToggle: { model.toggleSentinelProfileEnabled(profile) },
                                onDryRun: { model.runSentinelSimulation(profileIds: [profile.id]) },
                                onEdit: { onEditProfile(profile) },
                                onDuplicate: { model.duplicateSentinelProfile(profile) },
                                onRemove: { model.deleteSentinelProfile(profile) }
                            )
                            .disabled(!model.sentinelCanEdit || !model.sentinelPage.ready(.profiles))
                        }
                    }
                }
            }
        }
    }
}

private struct SentinelProfileRowCard: View {
    @Environment(\.uiTheme) private var theme
    let profile: SentinelJobProfile
    let globalCeiling: SentinelGlobalMode
    let isSimulating: Bool
    let onToggle: () -> Void
    let onDryRun: () -> Void
    let onEdit: () -> Void
    let onDuplicate: () -> Void
    let onRemove: () -> Void

    private var effectiveMode: SentinelGlobalMode {
        SentinelOperatingMode.resolveEffective(profileMode: profile.mode, globalCeiling: globalCeiling)
    }

    private var primaryTriggerSummary: String {
        guard let t = profile.triggers.first else { return "No triggers" }
        if let glob = t.pathGlob, !glob.isEmpty {
            return glob
        }
        if let pct = t.headroomBelowPercent {
            return "Headroom < \(Int(pct))%"
        }
        if let mins = t.intervalMinutes {
            return "Every \(mins)m"
        }
        return t.kind.displayLabel
    }

    var body: some View {
        SurfacePanel(padding: 14) {
            HStack(spacing: 14) {
                ThemedSwitch(
                    isOn: profile.enabled,
                    accessibilityLabel: "Toggle \(profile.name)"
                ) {
                    onToggle()
                }

                VStack(alignment: .leading, spacing: 4) {
                    // Strict badge budget: max 1 semantic status + 1 category/origin tag
                    HStack(spacing: 8) {
                        Text(profile.name)
                            .font(theme.displayFont(14, weight: .bold))
                            .foregroundStyle(profile.enabled ? theme.textPrimary : theme.textSecondary)
                        SentinelStatusTag(
                            label: effectiveMode.displayLabel,
                            tint: effectiveMode == .observeOnly ? theme.textSecondary : (effectiveMode == .autoTrash ? theme.warning : theme.accent)
                        )
                        SentinelCategoryTag(label: profile.origin.displayLabel)
                    }

                    Text(primaryTriggerSummary)
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(profile.id) · \(profile.category.displayLabel) · min age \(profile.guards.minAgeHours)h · cap \(SentinelConfigFieldFormatter.formatBytes(profile.budget.maxBytesPerRun))")
                        .font(theme.bodyFont(11.5))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 10)

                HStack(spacing: 6) {
                    SecondaryActionButton(title: "Dry-Run", icon: "play", disabled: isSimulating) {
                        onDryRun()
                    }
                    SecondaryActionButton(title: "Edit", icon: "pencil") {
                        onEdit()
                    }
                    SecondaryActionButton(title: "Duplicate", icon: "doc.on.doc") {
                        onDuplicate()
                    }
                    if profile.origin != .bundled {
                        SecondaryActionButton(title: "Remove", icon: "trash") {
                            onRemove()
                        }
                    }
                }
            }
        }
    }
}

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
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Approval-Gated Self-Learning Proposals")
                        .font(theme.displayFont(14.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Detected patterns land in sentinel-proposals.json and never create or enable a profile until you approve.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(
                    title: model.isSentinelScanningProposals ? "Scanning…" : "Scan for Patterns",
                    icon: "wand.and.stars",
                    disabled: model.isSentinelScanningProposals || !model.sentinelCanEdit || !model.sentinelPage.ready(.proposals)
                ) {
                    model.scanForSentinelProposals()
                }
            }

            if let note = model.sentinelPage.note(.proposals) {
                Text("Proposals · " + note)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.sentinelPage.hasValue(.proposals) {
                Spacer(minLength: 0)
            } else if pendingProposals.isEmpty && resolvedProposals.isEmpty {
                SurfacePanel(padding: 24) {
                    VStack(spacing: 6) {
                        Text("No pending proposals")
                            .font(theme.displayFont(14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("As Sentinel observes recurring growth hotspots, inode storms, or repeated manual cleanups, candidate profiles will appear here for your approval.")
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
                                Text("Resolved History (\(resolvedProposals.count))")
                                    .font(theme.bodyFont(12, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                            }
                            .padding(.top, 8)

                            ForEach(resolvedProposals.prefix(15)) { proposal in
                                SurfacePanel(padding: 12) {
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
                                            label: proposal.state == .approved ? "Approved" : "Dismissed",
                                            tint: proposal.state == .approved ? theme.success : theme.textMuted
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
                HStack(spacing: 8) {
                    Text(proposal.draftProfile.name)
                        .font(theme.displayFont(14.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    SentinelStatusTag(label: "Pending Approval", tint: theme.warning)
                    SentinelCategoryTag(label: proposal.evidence.kind.displayLabel)
                    Spacer()
                    Text("Defaults to Observe & Alert")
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

                HStack(spacing: 12) {
                    Text("Dry-Run Preview: \(proposal.previewMatchCount) match\(proposal.previewMatchCount == 1 ? "" : "es") · \(model.formatBytes(proposal.previewBytes)) · \(proposal.previewBlockedCount) blocked")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    SecondaryActionButton(title: "Approve & Enable", icon: "checkmark.circle") {
                        onApprove()
                    }
                    SecondaryActionButton(title: "Customize", icon: "slider.horizontal.3") {
                        onCustomize()
                    }
                    SecondaryActionButton(title: "Dismiss / Mark Keep", icon: "hand.raised") {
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
        VStack(spacing: 12) {
            HStack {
                ThemedSegmentedControl(
                    selection: filterCategory,
                    options: Self.filterOptions
                ) { next in
                    filterCategory = next
                }
                Spacer()
                if model.sentinelPage.ready(.events) {
                    Text("\(visibleEvents.count) record\(visibleEvents.count == 1 ? "" : "s")")
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textMuted)
                }
                SecondaryActionButton(title: "Refresh", icon: "arrow.clockwise", disabled: model.isSentinelRefreshing) {
                    model.refreshSentinelState()
                }
            }

            if let note = model.sentinelPage.note(.events) {
                Text("Activity · " + note)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.sentinelPage.hasValue(.events) {
                Spacer(minLength: 0)
            } else if visibleEvents.isEmpty {
                SurfacePanel(padding: 24) {
                    Text("No Sentinel activity recorded yet. Run Simulate (Dry-Run) to test your profiles safely against all 9 guard stages.")
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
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

    private var kindTint: Color {
        switch event.kind {
        case "dead_letter": return theme.warning
        case "action": return theme.success
        case "dry_run": return theme.accent
        default: return theme.textSecondary
        }
    }

    private var kindLabel: String {
        switch event.kind {
        case "dead_letter": return "Blocked"
        case "action": return "Executed"
        case "dry_run": return "Dry-Run"
        case "observe": return "Observed"
        default: return "Lifecycle"
        }
    }

    var body: some View {
        SurfacePanel(padding: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        SentinelStatusTag(label: kindLabel, tint: kindTint)
                        if let stage = event.stage {
                            SentinelCategoryTag(label: "Stage \(stage.stageNumber) · \(stage.displayLabel)")
                        }
                        Text(event.profileId)
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textSecondary)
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

                    Text(event.path)
                        .font(theme.monoFont(11.5))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(event.detail)
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textSecondary)
                }

                VStack(spacing: 6) {
                    if event.kind == "action" {
                        SecondaryActionButton(title: "Reveal in Trash", icon: "folder") {
                            model.revealSentinelPathInFinder(event.path)
                        }
                    }
                    if !event.path.isEmpty, event.path.hasPrefix("/") {
                        SecondaryActionButton(title: "Mark Keep", icon: "hand.raised") {
                            model.markSentinelPathKeep(event.path)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Organism: Generative UI Profile Builder Sheet (Native Dynamic Form + Live Dry-Run Preview)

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
                    Text(linkedProposal != nil ? "Customize Proposal Before Approving" : (initialProfile != nil ? "Edit Sentinel Profile" : "New Profile with AI (Gen UI)"))
                        .font(theme.displayFont(16, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Describe what to watch in plain English or adjust the generated controls with live dry-run preview.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(title: "Close", icon: "xmark") {
                    previewTask?.cancel()
                    onClose()
                }
            }
            .padding(16)
            .background(theme.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.panelBorder).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Prompt / Iterative Refinement Card
                    SurfacePanel(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(session == nil ? "Describe Protection Goal" : "Refine Profile with AI")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)

                            HStack(spacing: 8) {
                                TextField(
                                    session == nil ? "Describe what Sentinel should watch…" : "Ask for a tweak (e.g. skip < 7 days)…",
                                    text: $promptText
                                )
                                .textFieldStyle(.plain)
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textPrimary)
                                .onSubmit { runAiGeneration() }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .clickToType()
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.surface))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))

                                SecondaryActionButton(
                                    title: isGenerating ? "Building…" : (session == nil ? "Generate Profile" : "Refine"),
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
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.octagon.fill")
                                .foregroundStyle(theme.danger)
                            Text(err)
                                .font(theme.bodyFont(12))
                                .foregroundStyle(theme.danger)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.danger.opacity(0.12)))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.danger.opacity(0.4), lineWidth: 1))
                    }

                    if let current = session {
                        // 2. Identity Fields (Persistent Labels)
                        SurfacePanel(padding: 14) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Profile Name")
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
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.surface))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Profile ID (slug)")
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
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.surface))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.controlBorder, lineWidth: 1))
                                }
                            }
                        }

                        // 3. Dynamically Rendered Typed config_ui Controls
                        SurfacePanel(padding: 14) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Generated Configuration Controls")
                                        .font(theme.displayFont(14, weight: .bold))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer()
                                    Text("\(current.profile.configUi.count) bound fields")
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textMuted)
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

                        // 4. Live Inline Dry-Run Preview
                        SurfacePanel(elevated: true, padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Live Dry-Run Preview (Zero Disk Mutations)")
                                        .font(theme.displayFont(13.5, weight: .bold))
                                        .foregroundStyle(theme.textPrimary)
                                    Spacer()
                                    if isPreviewing {
                                        ProgressView().controlSize(.small)
                                    }
                                    SecondaryActionButton(title: "Re-Evaluate", icon: "arrow.clockwise", disabled: isPreviewing) {
                                        schedulePreview()
                                    }
                                }

                                if let preview = previewSummary {
                                    Text("\(preview.outcome.matched.count) matching item\(preview.outcome.matched.count == 1 ? "" : "s") · \(model.formatBytes(preview.outcome.totalMatchedBytes)) · \(preview.outcome.deadLetters.count) blocked by safety gates")
                                        .font(theme.monoFont(11.5))
                                        .foregroundStyle(theme.textPrimary)

                                    ForEach(preview.outcome.matched.prefix(8)) { match in
                                        HStack(spacing: 8) {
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
                                            Text("Blocked (Stage \(dl.stage.stageNumber)):")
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
                                    Text("Adjust any control above to inspect exact matching paths before saving.")
                                        .font(theme.bodyFont(12))
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                        }

                        // 5. Collapsible Raw TOML Two-Way Disclosure
                        SurfacePanel(padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Button {
                                        showRawToml.toggle()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: showRawToml ? "chevron.down" : "chevron.right")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(theme.textSecondary)
                                            Text("Raw TOML (Two-Way Sync)")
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
                                        .foregroundStyle(theme.textPrimary)
                                        .frame(minHeight: 190)
                                        .padding(8)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }

            // Sheet Footer (Single Primary CTA)
            HStack {
                if let current = session {
                    Text("Mode: \(current.profile.mode.displayLabel) · schema_version = \(current.profile.schemaVersion)")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                } else {
                    Text("Enter a prompt above to generate a validated profile.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(title: "Cancel") {
                    previewTask?.cancel()
                    onClose()
                }
                PrimaryActionButton(
                    title: linkedProposal != nil ? "Approve & Save" : "Save Profile",
                    icon: "checkmark.shield",
                    disabled: session == nil || validationError != nil
                ) {
                    saveAndClose()
                }
            }
            .padding(16)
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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(field.label)
                    .font(theme.bodyFont(12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(field.keyPath)
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
                Spacer()
                if isHighlighted {
                    SentinelStatusTag(label: "Updated", tint: theme.accent)
                }
            }

            controlBody

            if let help = field.helpText, !help.isEmpty {
                Text(help)
                    .font(theme.bodyFont(11.5))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                .fill(isHighlighted ? theme.accent.opacity(theme.isDark ? 0.10 : 0.06) : (theme.isDark ? theme.canvas : theme.elevated.opacity(0.45)))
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
                    Text("Starter & Heavyweight Templates")
                        .font(theme.displayFont(16, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Clone any template into ~/.config/\(AppFolders.current.settings().lastPathComponent)/sentinel/profiles/ in safe Observe & Alert mode.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                SecondaryActionButton(title: "Close", icon: "xmark", action: onClose)
            }
            .padding(16)
            .background(theme.surface)
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.panelBorder).frame(height: 1)
            }

            if starterProfiles.isEmpty {
                VStack(spacing: 8) {
                    Text("No bundled starter templates found")
                        .font(theme.displayFont(14, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Text("Starter templates live under sentinel-profiles/ in the repository or app bundle Resources.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(starterProfiles) { starter in
                            SurfacePanel(padding: 14) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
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
                                    SecondaryActionButton(title: "Add & Observe", icon: "plus.circle") {
                                        model.cloneStarterProfileToUser(starter)
                                        onClose()
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 680, height: 540)
        .background(theme.canvas)
    }
}
