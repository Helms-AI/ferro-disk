import AppKit
import FerroDiskAcp
import FerroDiskScanner
import QuickLook
import SwiftUI

struct FerroBundledAssetIcon: View {
    @Environment(\.uiTheme) private var theme
    let resourceName: String
    let fallbackSymbol: String
    var size: CGFloat = 24

    var body: some View {
        if let url = Bundle.module.url(forResource: resourceName, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: theme.radius(upTo: max(4, size * 0.22)), style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: theme.radius(upTo: max(4, size * 0.22)), style: .continuous)
                    .fill(theme.elevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.radius(upTo: max(4, size * 0.22)), style: .continuous)
                            .strokeBorder(theme.panelBorder, lineWidth: 1)
                    )
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - Shared Pure Scope & Formatting Helpers

private func compactDisplayPath(_ path: String) -> String {
    let home = NSHomeDirectory()
    if path == home { return "Home (~)" }
    if path.hasPrefix(home + "/") {
        return "~" + String(path.dropFirst(home.count))
    }
    return path
}

private func scopeMenuOptions(volumes: [MountedVolumeOption]) -> [ThemedMenuOption<String>] {
    let home = NSHomeDirectory()
    let downloads = "\(home)/Downloads"
    var options: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: home, label: "Home (~)"),
        ThemedMenuOption(value: downloads, label: "Downloads", detail: "~/Downloads"),
    ]
    for vol in volumes where vol.id != home && vol.id != downloads {
        options.append(ThemedMenuOption(value: vol.id, label: vol.name, detail: vol.id))
    }
    return options
}

private func fallbackScopeLabel(_ path: String) -> String {
    let home = NSHomeDirectory()
    if path == home { return "Home (~)" }
    if path == "\(home)/Downloads" { return "Downloads" }
    if path == "/" { return "Macintosh HD" }
    let leaf = URL(fileURLWithPath: path).lastPathComponent
    return leaf.isEmpty ? path : leaf
}

private func duplicateMinSizeLabel(_ minKB: Int) -> String {
    if minKB >= 1024 {
        let mb = minKB / 1024
        return "≥ \(mb) MB"
    }
    return "≥ \(minKB) KB"
}

// MARK: - Screen 01: AI Core (Live Conversational Command Studio)

struct AiCommandStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var draftPrompt: String = ""
    @State private var expandedThinkingIds: Set<UUID> = []
    @State private var autoFollowStream: Bool = true

    private static let guardModeOptions: [ThemedMenuOption<Bool>] = [
        ThemedMenuOption(value: false, label: "Read-only"),
        ThemedMenuOption(value: true, label: "Propose"),
    ]

    private var providerOptions: [ThemedMenuOption<String>] {
        let probed = model.availableAiProviders
        if probed.isEmpty {
            return [ThemedMenuOption(value: "local", label: "Local Telemetry", detail: "Built-in")]
        }
        return probed.map { entry in
            let detailText: String
            if entry.isAvailable {
                let badge = entry.descriptor.transport.displayBadge
                if let ver = entry.version, !ver.isEmpty {
                    detailText = "\(badge) · \(ver)"
                } else {
                    detailText = badge
                }
            } else {
                detailText = "Not installed"
            }
            return ThemedMenuOption(
                value: entry.id,
                label: entry.descriptor.displayName,
                detail: detailText
            )
        }
    }

    private var voiceOptions: [ThemedMenuOption<VoiceSurfaceBinding>] {
        let defaultLabel: String
        if let def = model.systemDefaultVoiceProfile {
            defaultLabel = "Default · \(model.shortVoiceLabel(for: def))"
        } else {
            defaultLabel = "System Default"
        }
        var opts: [ThemedMenuOption<VoiceSurfaceBinding>] = [
            ThemedMenuOption(value: .inheritSystemDefault, label: defaultLabel),
        ]
        for entry in model.voiceProfiles {
            opts.append(
                ThemedMenuOption(
                    value: .explicit(providerID: entry.providerId),
                    label: model.shortVoiceLabel(for: entry),
                    detail: entry.spec.tone
                )
            )
        }
        if let missingId = model.unavailableVoiceProviderID(for: model.voicePreferences.binding(for: .detectiveChat)) {
            opts.append(
                ThemedMenuOption(value: .explicit(providerID: missingId), label: "\(missingId) (Unavailable)")
            )
        }
        opts.append(ThemedMenuOption(value: .disabled, label: "Voice Off"))
        return opts
    }

    private var activeProviderLabel: String {
        model.availableAiProviders.first(where: { $0.id == model.selectedAiAgent })?.descriptor.displayName ?? "Local Telemetry"
    }

    private var stagedReclaimBytes: Int64 {
        model.totalSelectedReclaimBytes
    }

    private var canSend: Bool {
        !model.isAiThinking && !draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sessionDotColor: Color {
        switch model.aiSessionState {
        case "Streaming…", "Connecting…": return theme.accent
        case "Connected": return theme.success
        case "Offline Fallback": return theme.warning
        default: return theme.textMuted
        }
    }

    var body: some View {
        HStack(spacing: theme.spaceLg) {
            VStack(spacing: theme.spaceMd) {
                // Compact session status & control strip
                HStack(spacing: 10) {
                    FerroBundledAssetIcon(
                        resourceName: "ferro-detective-256",
                        fallbackSymbol: "sparkle.magnifyingglass",
                        size: 28
                    )
                    Circle().fill(sessionDotColor).frame(width: 7, height: 7)
                    Text(activeProviderLabel)
                        .font(theme.displayFont(13, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Text(model.aiTransportLabel)
                        .font(theme.monoFont(10.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.elevated))
                        .overlay(RoundedRectangle(cornerRadius: theme.badgeRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
                    Text(model.aiSessionState)
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                    Spacer()
                    if model.isProbingAiProviders {
                        Text("Probing…")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    if model.streamingDraft.isActive {
                        SecondaryActionButton(
                            title: autoFollowStream ? "Following" : "Jump to Latest",
                            icon: autoFollowStream ? "arrow.down.circle.fill" : "arrow.down.circle"
                        ) {
                            autoFollowStream.toggle()
                        }
                    }
                    SecondaryActionButton(title: "New Session", icon: "plus") {
                        expandedThinkingIds.removeAll()
                        autoFollowStream = true
                        model.resetAiSession(clearMessages: true)
                    }
                }
                .padding(.horizontal, theme.spaceMd)
                .padding(.vertical, theme.spaceSm)
                .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1))

                // Live Execution Plan strip (shown when agent emits a plan)
                if !model.aiPlanEntries.isEmpty {
                    SurfacePanel(padding: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("EXECUTION PLAN")
                                .font(theme.monoFont(10.5, weight: .medium))
                                .foregroundStyle(theme.textMuted)
                            ForEach(model.aiPlanEntries) { entry in
                                HStack(spacing: theme.spaceSm) {
                                    Image(systemName: planIcon(for: entry.status))
                                        .font(.system(size: 11))
                                        .foregroundStyle(planColor(for: entry.status))
                                    Text(entry.content)
                                        .font(theme.bodyFont(12))
                                        .foregroundStyle(entry.status == .completed ? theme.textMuted : theme.textPrimary)
                                        .lineLimit(2)
                                    Spacer()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                // Live streaming chat transcript (isolated draft card eliminates jitter)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: theme.spaceMd) {
                            ForEach(model.aiMessages) { msg in
                                messageRow(msg)
                                    .id(msg.id)
                            }

                            AiStreamingMessageCard(draft: model.streamingDraft)

                            ForEach(model.pendingAiPermissions) { req in
                                permissionCard(req)
                            }

                            Color.clear
                                .frame(height: 1)
                                .id("ai_transcript_bottom")
                        }
                        .padding(theme.spaceXs)
                    }
                    .onChange(of: model.aiMessages.count) { _, _ in
                        if autoFollowStream {
                            scrollTranscriptToBottom(proxy)
                        }
                    }
                    .onChange(of: model.streamingDraft.isActive) { _, active in
                        if active && autoFollowStream {
                            scrollTranscriptToBottom(proxy)
                        }
                    }
                    .onChange(of: model.streamingDraft.scrollTick) { _, _ in
                        if autoFollowStream && model.streamingDraft.isActive {
                            scrollTranscriptToBottom(proxy)
                        }
                    }
                }

                // Persistent single-line quick prompts above composer (zero pop-in/out jump)
                HStack(spacing: theme.spaceSm) {
                    quickChip("Investigate what is filling \(model.volume.name)")
                    quickChip("What processes are busiest?")
                    quickChip("Audit worktrees & builds")
                    Spacer(minLength: 0)
                }
                .opacity(model.isAiThinking ? 0.45 : 1.0)
                .allowsHitTesting(!model.isAiThinking)

                // Composer
                SurfacePanel(elevated: true, padding: theme.spaceMd) {
                    VStack(spacing: 10) {
                        TextField("Ask about caches, files, or processes…", text: $draftPrompt)
                            .textFieldStyle(.plain)
                            .font(theme.bodyFont(13))
                            .foregroundStyle(theme.textPrimary)
                            .onSubmit { submit() }
                            .padding(.vertical, theme.spaceXs)
                            .clickToType()
                        HStack(spacing: 10) {
                            ThemedMenuPicker(
                                selection: model.selectedAiAgent,
                                options: providerOptions,
                                icon: "cpu",
                                width: 162
                            ) { model.switchAiProvider($0) }

                            ThemedMenuPicker(
                                selection: model.voicePreferences.binding(for: .detectiveChat),
                                options: voiceOptions,
                                icon: "waveform",
                                fallbackLabel: model.activeDetectiveVoiceLabel,
                                width: 172
                            ) { model.setVoiceBinding($0, for: .detectiveChat) }

                            HStack(spacing: 6) {
                                Image(systemName: model.aiMutationsOn ? "exclamationmark.shield" : "lock.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(model.aiMutationsOn ? theme.warning : theme.success)
                                ThemedSegmentedControl(
                                    selection: model.aiMutationsOn,
                                    options: Self.guardModeOptions
                                ) { wantsPropose in
                                    if wantsPropose != model.aiMutationsOn {
                                        model.toggle("ai_mutations")
                                    }
                                }
                            }

                            Spacer()
                            if model.isAiThinking {
                                SecondaryActionButton(title: "Stop", icon: "stop.fill") {
                                    model.cancelAiPrompt()
                                }
                            } else {
                                PrimaryActionButton(title: "Send", icon: "arrow.up", disabled: !canSend) { submit() }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Live System Context Rail (scroll-safe on shorter viewports)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: theme.spaceMd) {
                    Text("LIVE SYSTEM CONTEXT").font(theme.monoFont(11, weight: .medium)).foregroundStyle(theme.textMuted)

                SurfacePanel(padding: 14) {
                    VStack(spacing: theme.spaceSm) {
                        Text("Disk Pressure Gauge").font(theme.bodyFont(12, weight: .medium)).foregroundStyle(theme.textSecondary).frame(maxWidth: .infinity, alignment: .leading)
                        Text(model.volume.percentLabel).font(theme.numericFont(30, weight: .bold)).foregroundStyle(theme.accent)
                        Text(model.volume.isKnown ? "\(model.volume.name) · \(model.formatBytes(model.volume.freeBytes)) free" : "Disk space unavailable").font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity)
                }

                SurfacePanel(padding: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: model.aiMutationsOn ? "exclamationmark.shield" : "lock.shield.fill")
                            .foregroundStyle(model.aiMutationsOn ? theme.warning : theme.success)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.aiMutationsOn ? "Approval-Gated Proposals" : "Read-Only Guard Active")
                                .font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                            Text(model.aiMutationsOn ? "Every proposal requires your explicit click." : "Destructive requests are auto-declined.")
                                .font(theme.bodyFont(11)).foregroundStyle(theme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // High-Impact Detective Findings Card
                SurfacePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: theme.spaceSm) {
                        HStack(spacing: theme.spaceSm) {
                            Text("High-Impact Findings")
                                .font(theme.bodyFont(12, weight: .semibold))
                                .foregroundStyle(theme.textSecondary)
                            Spacer()
                            Button {
                                model.scanDevFootprints()
                            } label: {
                                Text(model.isScanningDevFootprints ? "Scanning…" : "Rescan")
                                    .font(theme.monoFont(10.5, weight: .medium))
                                    .foregroundStyle(model.isScanningDevFootprints ? theme.textMuted : theme.accent)
                            }
                            .buttonStyle(.wholeArea)
                            .allowsHitTesting(!model.isScanningDevFootprints)
                        }

                        if let report = model.devFootprintReport {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(model.formatBytes(report.reclaimableBytes))
                                    .font(theme.numericFont(22, weight: .bold))
                                    .foregroundStyle(theme.textPrimary)
                                Text("reclaimable")
                                    .font(theme.monoFont(10.5))
                                    .foregroundStyle(theme.textMuted)
                            }
                            Text("\(report.findings.count) found · \(report.protectedCount) protected")
                                .font(theme.monoFont(10.5))
                                .foregroundStyle(theme.textMuted)

                            if !report.findings.isEmpty {
                                Divider().overlay(theme.borderSubtle)
                                ForEach(report.findings.prefix(3)) { finding in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(finding.label)
                                                .font(theme.bodyFont(11.5, weight: .medium))
                                                .foregroundStyle(theme.textPrimary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Spacer()
                                            Text(model.formatBytes(finding.allocatedBytes))
                                                .font(theme.monoFont(11))
                                                .foregroundStyle(finding.canProposeCleanup ? theme.textPrimary : theme.textMuted)
                                        }
                                        HStack(spacing: 6) {
                                            Text(finding.category.displayLabel)
                                                .font(theme.monoFont(10))
                                                .foregroundStyle(theme.textMuted)
                                            Text("·")
                                                .foregroundStyle(theme.textMuted)
                                            Text(finding.safety.riskLabel)
                                                .font(theme.monoFont(10))
                                                .foregroundStyle(finding.canProposeCleanup ? (finding.safety == .cautionRedownloadable ? theme.warning : theme.success) : theme.textSecondary)
                                        }
                                    }
                                }
                            } else {
                                Text("No large rebuildable dev footprints detected.")
                                    .font(theme.bodyFont(11))
                                    .foregroundStyle(theme.textMuted)
                            }
                        } else if model.isScanningDevFootprints {
                            Text("Scanning worktrees, builds, VMs, and ML caches…")
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        } else {
                            Text("Detective scan queued on idle.")
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                SurfacePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: theme.spaceSm) {
                        Text("Live Reclaimable Strata").font(theme.bodyFont(12, weight: .semibold)).foregroundStyle(theme.textSecondary)
                        Text(model.formatBytes(stagedReclaimBytes))
                            .font(theme.numericFont(24, weight: .bold)).foregroundStyle(theme.textPrimary)
                        Divider().overlay(theme.borderSubtle)
                        let rows = model.selectedStrataSummary
                        if rows.isEmpty {
                            Text("No reclaimable strata selected")
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        } else {
                            ForEach(rows) { row in
                                HStack {
                                    Text(row.title).font(theme.bodyFont(11.5)).foregroundStyle(theme.textSecondary).lineLimit(1)
                                    Spacer()
                                    Text(model.formatBytes(row.selectedBytes)).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                                }
                            }
                        }
                    }
                }
                // Universal Detective MCP Server Card
                SurfacePanel(padding: theme.spaceMd) {
                    HStack(spacing: 10) {
                        FerroBundledAssetIcon(
                            resourceName: "ferro-mcp-256",
                            fallbackSymbol: "cable.connector",
                            size: 28
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Detective MCP Server")
                                    .font(theme.bodyFont(12, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Spacer(minLength: 4)
                                Button {
                                    model.syncUniversalMcpHarnesses(forceInstall: true)
                                } label: {
                                    Text(model.isSyncingMcpHarnesses ? "Syncing…" : "Sync")
                                        .font(theme.monoFont(10.5, weight: .medium))
                                        .foregroundStyle(model.isSyncingMcpHarnesses ? theme.textMuted : theme.accent)
                                }
                                .buttonStyle(.wholeArea)
                                .allowsHitTesting(!model.isSyncingMcpHarnesses)
                            }
                            let harnessNote: String = {
                                if let report = model.mcpSyncReport, report.detectedCount > 0 {
                                    return "\(model.mcpDetectiveToolCount) tools · \(model.mcpPlaybookCount) playbooks · \(report.registeredCount)/\(report.detectedCount) harnesses"
                                }
                                return model.isMcpDetectiveAvailable
                                    ? "\(model.mcpDetectiveToolCount) tools · \(model.mcpPlaybookCount) playbooks ready"
                                    : "Embedded in release app"
                            }()
                            Text(harnessNote)
                                .font(theme.monoFont(10))
                                .foregroundStyle(model.isMcpDetectiveAvailable ? theme.success : theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)
            }
            }
            .frame(width: 290)
        }
        .padding(18)

    }

    @ViewBuilder
    private func messageRow(_ msg: AiChatMessage) -> some View {
        if msg.isUser {
            HStack {
                Spacer()
                Text(msg.text)
                    .font(theme.bodyFont(13))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(theme.elevated))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusMd).strokeBorder(theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1))
            }
        } else {
            SurfacePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill").font(.system(size: 10)).foregroundStyle(theme.accent)
                        Text(msg.providerLabel)
                            .font(theme.displayFont(13, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        if msg.isStreaming {
                            Text("Streaming…")
                                .font(theme.monoFont(10.5))
                                .foregroundStyle(theme.accent)
                        }
                        Spacer()
                    }

                    // Collapsible Thinking block
                    if !msg.thinkingText.isEmpty {
                        let isExpanded = expandedThinkingIds.contains(msg.id)
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                if isExpanded {
                                    expandedThinkingIds.remove(msg.id)
                                } else {
                                    expandedThinkingIds.insert(msg.id)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(theme.reason)
                                    Text("Reasoning")
                                        .font(theme.monoFont(11, weight: .medium))
                                        .foregroundStyle(theme.textSecondary)
                                }
                            }
                            .buttonStyle(.wholeArea)

                            if isExpanded {
                                Text(msg.thinkingText)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textSecondary)
                                    .padding(theme.spaceSm)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.reasonSoft))
                            }
                        }
                    }

                    // Tool call status rows
                    if !msg.toolCalls.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(msg.toolCalls) { call in
                                HStack(spacing: theme.spaceSm) {
                                    Image(systemName: call.kind.symbolName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.textSecondary)
                                        .frame(width: 14)
                                    Text(call.name)
                                        .font(theme.monoFont(11.5, weight: .medium))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Circle()
                                        .fill(toolDotColor(for: call.status))
                                        .frame(width: 6, height: 6)
                                    Text(toolStatusLabel(for: call.status))
                                        .font(theme.monoFont(10.5))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                            }
                        }
                    }

                    if !msg.text.isEmpty {
                        Text(msg.text)
                            .font(theme.bodyFont(13))
                            .lineSpacing(3)
                            .foregroundStyle(theme.textSecondary)
                            .textSelection(.enabled)
                    } else if msg.isStreaming {
                        Text("Waiting for response…")
                            .font(theme.bodyFont(12.5))
                            .foregroundStyle(theme.textMuted)
                    }

                    // Approval-gated executable Cleanup Proposal cards
                    if !msg.proposals.isEmpty {
                        VStack(alignment: .leading, spacing: theme.spaceSm) {
                            ForEach(msg.proposals) { prop in
                                proposalCard(prop, messageId: msg.id)
                            }
                        }
                    }

                    if !msg.isStreaming, let act = msg.actionTitle, let target = msg.actionTargetScreen {
                        SecondaryActionButton(title: act, icon: "arrow.right") {
                            model.navigate(target)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func permissionCard(_ req: AcpPermissionRequest) -> some View {
        SurfacePanel(elevated: true, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: theme.spaceSm) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.warning)
                    Text("Approval Required")
                        .font(theme.displayFont(12.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer()
                    Text(req.toolKind.rawValue.capitalized)
                        .font(theme.monoFont(10.5))
                        .foregroundStyle(theme.textMuted)
                }
                Text(req.title)
                    .font(theme.bodyFont(12.5))
                    .foregroundStyle(theme.textSecondary)
                HStack(spacing: theme.spaceSm) {
                    ForEach(req.options) { opt in
                        if opt.kind.isAllow {
                            PrimaryActionButton(title: opt.label, icon: "checkmark") {
                                model.resolveAiPermission(requestId: req.requestId, resolution: .selected(optionId: opt.optionId))
                            }
                        } else {
                            SecondaryActionButton(title: opt.label, icon: "xmark") {
                                model.resolveAiPermission(requestId: req.requestId, resolution: .selected(optionId: opt.optionId))
                            }
                        }
                    }
                    if req.options.isEmpty {
                        SecondaryActionButton(title: "Decline", icon: "xmark") {
                            model.resolveAiPermission(requestId: req.requestId, resolution: .declined)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func proposalCard(_ prop: AcpCleanupProposal, messageId: UUID) -> some View {
        VStack(alignment: .leading, spacing: theme.spaceSm) {
            HStack(spacing: theme.spaceSm) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.accent)
                Text(prop.title)
                    .font(theme.bodyFont(12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(prop.riskLabel)
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
                Spacer()
                Text(model.formatBytes(prop.estimatedBytes))
                    .font(theme.monoFont(12, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
            }
            Text(prop.reason)
                .font(theme.bodyFont(11.5))
                .foregroundStyle(theme.textSecondary)
                .lineLimit(2)
            if let firstPath = prop.targetPaths.first {
                Text(prop.targetPaths.count == 1 ? compactDisplayPath(firstPath) : "\(compactDisplayPath(firstPath)) (+\(prop.targetPaths.count - 1) more)")
                    .font(theme.monoFont(10.5))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: theme.spaceSm) {
                switch prop.status {
                case .pending:
                    PrimaryActionButton(
                        title: model.isDryRunMode ? "Preview Cleanup" : "Approve & Trash",
                        icon: model.isDryRunMode ? "eye" : "trash"
                    ) {
                        model.approveAiProposal(prop.id, messageId: messageId)
                    }
                    SecondaryActionButton(title: "Decline", icon: "xmark") {
                        model.declineAiProposal(prop.id, messageId: messageId)
                    }
                case .executed:
                    Label("Moved to Trash · Verified", systemImage: "checkmark.circle.fill")
                        .font(theme.monoFont(11, weight: .medium))
                        .foregroundStyle(theme.success)
                case .dryRunComplete:
                    Label("Dry-Run Logged · No files moved", systemImage: "eye")
                        .font(theme.monoFont(11, weight: .medium))
                        .foregroundStyle(theme.warning)
                case .declined:
                    Text("Declined")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                case .blocked:
                    Text("Blocked by protection guard")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.danger)
                }
                Spacer()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1))
    }

    private func planIcon(for status: AcpPlanEntryStatus) -> String {
        switch status {
        case .completed: return "checkmark"
        case .inProgress: return "circle.inset.filled"
        default: return "circle"
        }
    }

    private func planColor(for status: AcpPlanEntryStatus) -> Color {
        switch status {
        case .completed: return theme.success
        case .inProgress: return theme.accent
        default: return theme.textMuted
        }
    }

    private func toolDotColor(for status: AcpToolCallStatus) -> Color {
        switch status {
        case .completed: return theme.success
        case .failed: return theme.danger
        case .inProgress: return theme.accent
        default: return theme.textMuted
        }
    }

    private func toolStatusLabel(for status: AcpToolCallStatus) -> String {
        switch status {
        case .completed: return "Done"
        case .failed: return "Failed"
        case .inProgress: return "Running"
        case .pending: return "Queued"
        case .other: return "Active"
        }
    }

    private func quickChip(_ text: String) -> some View {
        Button {
            autoFollowStream = true
            model.submitAiPrompt(text, agent: model.selectedAiAgent)
        } label: {
            Text(text)
                .font(theme.bodyFont(11.5))
                .foregroundStyle(theme.isHighContrast ? theme.textPrimary : theme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: theme.buttonRadius).fill(theme.surface))
                .overlay(RoundedRectangle(cornerRadius: theme.buttonRadius).strokeBorder(theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1))
        }
        .buttonStyle(.wholeArea)
    }

    private func scrollTranscriptToBottom(_ proxy: ScrollViewProxy) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            proxy.scrollTo("ai_transcript_bottom", anchor: .bottom)
        }
    }

    private func submit() {
        let q = draftPrompt
        guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draftPrompt = ""
        autoFollowStream = true
        model.submitAiPrompt(q, agent: model.selectedAiAgent)
    }
}

/// Isolated view observing only `AiStreamingDraft` so 40 Hz token pacing never
/// invalidates historical chat rows, toolbars, or the Live System Context rail.
private struct AiStreamingMessageCard: View {
    @Environment(\.uiTheme) private var theme
    let draft: AiStreamingDraft
    @State private var expandThinking: Bool = false

    var body: some View {
        if draft.isActive {
            SurfacePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(theme.accent)
                        Text(draft.providerLabel)
                            .font(theme.displayFont(13, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text(draft.phaseLabel)
                            .font(theme.monoFont(10.5))
                            .foregroundStyle(theme.accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                    }

                    if !draft.thinkingText.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                expandThinking.toggle()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: expandThinking ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(theme.reason)
                                    Text("Reasoning")
                                        .font(theme.monoFont(11, weight: .medium))
                                        .foregroundStyle(theme.textSecondary)
                                }
                            }
                            .buttonStyle(.wholeArea)

                            if expandThinking {
                                Text(draft.thinkingText)
                                    .font(theme.monoFont(11))
                                    .lineSpacing(2)
                                    .foregroundStyle(theme.textSecondary)
                                    .padding(theme.spaceSm)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.reasonSoft))
                            } else {
                                Text(latestThinkingSnippet(draft.thinkingText))
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(2)
                                    .truncationMode(.head)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .transaction { $0.animation = nil }
                    }

                    if !draft.toolCalls.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(draft.toolCalls) { call in
                                HStack(spacing: theme.spaceSm) {
                                    Image(systemName: call.kind.symbolName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.textSecondary)
                                        .frame(width: 14)
                                    Text(call.name)
                                        .font(theme.monoFont(11.5, weight: .medium))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Circle()
                                        .fill(call.status == .completed ? theme.success : (call.status == .failed ? theme.danger : theme.accent))
                                        .frame(width: 6, height: 6)
                                    Text(call.status == .completed ? "Done" : (call.status == .failed ? "Failed" : "Running"))
                                        .font(theme.monoFont(10.5))
                                        .foregroundStyle(theme.textMuted)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.elevated))
                            }
                        }
                        .transaction { $0.animation = nil }
                    }

                    Group {
                        if draft.visibleText.isEmpty {
                            Text(draft.toolCalls.isEmpty ? "Waiting for first token…" : "Reading tool output…")
                                .font(theme.bodyFont(13))
                                .foregroundStyle(theme.textMuted)
                        } else {
                            Text(draft.visibleText + " ▍")
                                .font(theme.bodyFont(13))
                                .lineSpacing(3)
                                .foregroundStyle(theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .transaction { $0.animation = nil }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .transaction { $0.animation = nil }
        }
    }

    private func latestThinkingSnippet(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 180 else { return trimmed }
        return "…" + String(trimmed.suffix(180))
    }
}

// MARK: - Screen 02: Storage -> Deep Cleanup (Storage Forge Home — 100% Live)

struct StorageForgeScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var confirmReclaim = false
    @State private var pendingCleanup: CleanupConfirmation?
    /// Nil until someone opens or closes a category. Until then, the largest one is open.
    @State private var chosenStrataIds: Set<String>?

    private var expandedStrataIds: Set<String> {
        chosenStrataIds ?? Set(model.strata.max { displayedBytes(for: $0) < displayedBytes(for: $1) }.map { [$0.id] } ?? [])
    }

    private var maxBytes: Int64 { max(1, model.strata.map(\.bytes).max() ?? 1) }

    private func displayedBytes(for item: StrataScanResult) -> Int64 {
        if let targets = model.strataTargets[item.id], !targets.isEmpty {
            if model.isStrataEnabled(item.id) {
                return targets.filter(\.enabled).reduce(0) { $0 + $1.bytes }
            }
            return targets.reduce(0) { $0 + $1.bytes }
        }
        return 0
    }

    private var cleanupNotice: String? {
        switch model.cleanupState {
        case .idle, .scanning:
            guard !model.strata.isEmpty else { return nil }
            if let date = model.screenCachedAt["storage_cleanup"] {
                return "Showing estimates from \(date.formatted(date: .abbreviated, time: .shortened)) while FerroDisk checks again."
            }
            return "Showing earlier estimates while FerroDisk checks again."
        case .applying:
            return "Checking what can be cleaned…"
        case .failed:
            return "FerroDisk couldn’t check these places. Select Rescan to try again."
        case .ready(let skipped):
            if model.strata.allSatisfy({ $0.bytes == 0 }) {
                return skipped > 0 ? "None of these places could be checked." : "There is nothing to clean."
            }
            if model.cleanupConfirmation == nil { return "Select something to clean." }
            return skipped > 0 ? "Places that changed or can’t be read were left out." : nil
        }
    }

    var body: some View {
        let selection = model.cleanupConfirmation
        let applying = model.cleanupState == .applying
        let label = model.isDryRunMode ? "Preview" : "Reclaim"
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                SurfacePanel(elevated: false, padding: theme.spaceXl) {
                    VStack(spacing: 22) {
                        Spacer(minLength: 4)
                        if model.volume.isKnown {
                            RadialMeterControl(
                                fraction: model.volume.usedFraction,
                                primaryValue: model.formatBytes(model.volume.freeBytes),
                                subtitle: "available of \(model.formatBytes(model.volume.totalBytes))",
                                detail: "\(model.volume.name) · APFS · \(model.volume.percentLabel)"
                            )
                        } else {
                            Label("Disk space unavailable", systemImage: "internaldrive")
                                .foregroundStyle(theme.textSecondary)
                        }
                        HStack(spacing: 10) {
                            PrimaryActionButton(
                                title: selection.map { "\(label) \(model.formatBytes($0.totalBytes))" } ?? label,
                                icon: model.isDryRunMode ? "eye" : "sparkles",
                                disabled: selection == nil
                            ) {
                                pendingCleanup = selection
                                confirmReclaim = selection != nil
                            }
                            SecondaryActionButton(title: "Rescan", icon: "arrow.clockwise", disabled: model.isScanningStrata || applying) {
                                model.runStrataScan()
                            }
                        }
                        if let notice = cleanupNotice {
                            Text(notice)
                                .font(theme.bodyFont(12))
                                .foregroundStyle(theme.textSecondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: 370)

                ScrollView {
                    VStack(spacing: theme.spaceMd) {
                        if model.strata.isEmpty {
                            SurfacePanel(padding: theme.spaceXl) {
                                HStack(spacing: theme.spaceMd) {
                                    if model.cleanupState != .failed { ProgressView().controlSize(.small) }
                                    Text(model.cleanupState == .failed ? "No verified estimates available." : "Checking caches, installers and logs…")
                                        .font(theme.bodyFont(13))
                                        .foregroundStyle(theme.textSecondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            ForEach(model.strata) { item in
                                let targets = model.strataTargets[item.id] ?? []
                                let isExpanded = expandedStrataIds.contains(item.id)
                                let isOn = model.isStrataEnabled(item.id)
                                let rowBytes = displayedBytes(for: item)

                                ExpandableStrataCard(
                                    item: item,
                                    targets: targets,
                                    ruleSummary: model.ruleSummary(forStratum: item.id),
                                    estimateText: model.formatBytes(rowBytes),
                                    fillFraction: max(0.06, Double(rowBytes) / Double(maxBytes)),
                                    isOn: isOn,
                                    isExpanded: isExpanded,
                                    formatBytes: { model.formatBytes($0) },
                                    onToggleStratum: { model.toggle(item.id) },
                                    onToggleExpand: {
                                        guard !targets.isEmpty else { return }
                                        withAnimation(theme.fastAnimation) {
                                            chosenStrataIds = expandedStrataIds.symmetricDifference([item.id])
                                        }
                                    },
                                    onToggleTarget: { targetId in
                                        model.toggleCleanupTarget(stratumId: item.id, targetId: targetId)
                                    }
                                )
                            }
                        }
                    }
                    .disabled(applying)
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: theme.spaceSm) {
                Image(systemName: "shield.checkered").font(.system(size: 12)).foregroundStyle(theme.success)
                Text("Everything goes to the Trash, and the space is free once you empty it. System files are never touched.")
                    .font(theme.bodyFont(11.5)).foregroundStyle(theme.textMuted)
                Spacer()
                if model.isScanningStrata {
                    Text("Measuring…").font(theme.bodyFont(11.5)).foregroundStyle(theme.textSecondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, theme.spaceSm)
            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.borderSubtle, lineWidth: 1))
        }
        .padding(18)
        .confirmationDialog(
            pendingCleanup?.dryRun == true ? "Preview the cleanup?" : "Move what you selected to the Trash?",
            isPresented: $confirmReclaim, presenting: pendingCleanup
        ) { selection in
            if selection.dryRun {
                Button("Preview it") { model.reclaimSelectedStrata(selection) }
            } else {
                Button("Move to Trash", role: .destructive) { model.reclaimSelectedStrata(selection) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { selection in
            let effect = selection.dryRun ? "No files will be moved." : "If one of them changed since the check, FerroDisk stops."
            Text("\(selection.paths.count) selected · \(model.formatBytes(selection.totalBytes)). \(effect)")
        }
    }
}

private func countedFiles(_ count: Int) -> String { "\(count.formatted()) \(count == 1 ? "file" : "files")" }

private struct ExpandableStrataCard: View {
    @Environment(\.uiTheme) private var theme
    let item: StrataScanResult
    let targets: [CleanupTargetItem]
    let ruleSummary: String
    let estimateText: String
    let fillFraction: Double
    let isOn: Bool
    let isExpanded: Bool
    let formatBytes: (Int64) -> String
    let onToggleStratum: () -> Void
    let onToggleExpand: () -> Void
    let onToggleTarget: (String) -> Void

    private var activeTargetCount: Int {
        isOn ? targets.filter(\.enabled).count : 0
    }

    private func riskTone(for label: String) -> StatusTone {
        switch label.lowercased() {
        case "safe": return .success
        case "caution": return .warning
        default: return .neutral
        }
    }

    var body: some View {
        SurfacePanel(elevated: false, highlighted: isExpanded, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: theme.spaceMd) {
                    Button(action: onToggleExpand) {
                        HStack(spacing: theme.spaceMd) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(targets.isEmpty ? Color.clear : theme.textMuted)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .frame(width: 12)

                            Image(systemName: item.icon)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(isOn ? theme.textPrimary : theme.textMuted)
                                .frame(width: 26)

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .font(theme.displayFont(14.5, weight: .bold))
                                            .foregroundStyle(theme.textPrimary)
                                        Text(
                                            targets.isEmpty
                                                ? "\(item.subtitle) · \(countedFiles(item.fileCount))"
                                                : "\(item.subtitle) · \(activeTargetCount) of \(targets.count) places · \(countedFiles(item.fileCount))"
                                        )
                                        .font(theme.bodyFont(11.5))
                                        .foregroundStyle(theme.textMuted)
                                        .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(estimateText)
                                        .font(theme.monoFont(12.5, weight: .medium))
                                        .foregroundStyle(isOn ? theme.textPrimary : theme.textMuted)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        theme.meterShape.fill(theme.meterTrack)
                                        theme.meterShape
                                            .fill(isOn ? theme.accent : theme.borderStrong)
                                            .frame(width: max(8, geo.size.width * CGFloat(fillFraction)))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.wholeArea)
                    .help(ruleSummary.isEmpty ? item.subtitle : ruleSummary)

                    ThemedSwitch(
                        isOn: isOn,
                        accessibilityLabel: item.title,
                        action: onToggleStratum
                    )
                }

                if isExpanded && !targets.isEmpty {
                    Divider().overlay(theme.borderSubtle)

                    VStack(spacing: 6) {
                        ForEach(targets) { target in
                            let active = isOn && target.enabled
                            let tooltipText = target.ruleDescription.map { desc in
                                desc.isEmpty ? compactDisplayPath(target.path) : desc
                            } ?? compactDisplayPath(target.path)

                            Button { onToggleTarget(target.id) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: target.enabled ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 13))
                                        .foregroundStyle(active ? theme.accent : theme.textMuted)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(target.label)
                                                .font(theme.bodyFont(12, weight: .medium))
                                                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                                                .lineLimit(1)
                                            if let risk = target.riskLabel, !risk.isEmpty {
                                                let tone = riskTone(for: risk)
                                                Text(risk)
                                                    .font(theme.monoFont(9.5, weight: .medium))
                                                    .foregroundStyle(theme.textPrimary)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                                                            .fill(theme.soft(tone))
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: theme.badgeRadius, style: .continuous)
                                                            .strokeBorder(theme.tint(tone).opacity(theme.isHighContrast ? 1 : 0.35), lineWidth: 1)
                                                    )
                                                    .fixedSize(horizontal: true, vertical: true)
                                            }
                                        }
                                        Text("\(compactDisplayPath(target.path)) · \(countedFiles(target.fileCount))")
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if target.riskLabel == CleanupRuleRisk.caution.displayLabel, let why = target.ruleDescription, !why.isEmpty {
                                            Text(why).font(theme.bodyFont(11.5)).foregroundStyle(theme.textSecondary)
                                        }
                                    }

                                    Spacer(minLength: 8)

                                    Text(formatBytes(target.bytes))
                                        .font(theme.monoFont(11.5, weight: .medium))
                                        .foregroundStyle(active ? theme.textPrimary : theme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                        .fill(theme.isDark ? theme.canvas.opacity(0.65) : theme.elevated.opacity(0.75))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                        .strokeBorder(active ? theme.controlBorder : theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1)
                                )
                                .opacity(isOn ? 1.0 : 0.55)
                            }
                            .buttonStyle(.wholeArea)
                            .help(tooltipText)
                        }
                    }
                    .padding(.leading, 12 + theme.spaceMd)
                }
            }
        }
    }
}

// MARK: - Screen 03: Files -> Large Files (Live Streaming File Radar)

struct FileRadarScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var selectedId: String? = nil
    @State private var quickLookURL: URL? = nil
    @State private var searchQuery: String = ""
    @State private var checkedRequest: LargeFileRequest?
    @State private var verifiedRemoval: LargeFileRemoval?
    @State private var pendingRemoval: LargeFileRemoval?
    @FocusState private var isSearchFocused: Bool

    private static let minSizeOptions: [ThemedMenuOption<Int>] = [
        ThemedMenuOption(value: 50, label: "≥ 50 MB"),
        ThemedMenuOption(value: 100, label: "≥ 100 MB"),
        ThemedMenuOption(value: 500, label: "≥ 500 MB"),
        ThemedMenuOption(value: 1024, label: "≥ 1 GB"),
    ]

    private static let categoryOptions: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: "all", label: "All"),
        ThemedMenuOption(value: "video", label: "Video"),
        ThemedMenuOption(value: "archives", label: "Archives"),
        ThemedMenuOption(value: "images", label: "Disk Images"),
        ThemedMenuOption(value: "models", label: "Models"),
        ThemedMenuOption(value: "packages", label: "Packages"),
    ]

    private var hasActiveFilter: Bool {
        model.largeFileCategory != "all" || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func stepFileSelection(delta: Int, in files: [LargeFileItem]) {
        guard !files.isEmpty else { return }
        let curIndex = selectedId.flatMap { id in files.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIndex = min(files.count - 1, max(0, curIndex + delta))
        selectedId = files[nextIndex].id
    }

    var body: some View {
        let files = model.filteredLargeFiles(matching: searchQuery)
        let selectedFile = selectedId.flatMap { id in files.first(where: { $0.id == id }) } ?? files.first
        let request = model.largeFileRequest(for: selectedFile)
        let removal = request == checkedRequest ? verifiedRemoval : nil
        let peakBytes = max(Int64(1), files.first?.bytes ?? 1)
        let elapsed = model.largeScanProgress.elapsedSeconds
        let duration = elapsed < 0.1 ? "<0.1s" : String(format: "%.1fs", elapsed)

        VStack(spacing: 14) {
            SurfacePanel(padding: theme.spaceMd) {
                VStack(spacing: theme.spaceSm) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(model.largeScanProgress.isRunning ? theme.accent : (model.largeFilesAreCurrent ? theme.success : theme.textMuted))
                            .frame(width: 7, height: 7)
                        Text("Found \(model.largeScanProgress.matchingCount.formatted()) files ≥ \(model.largeFileMinMB == 1024 ? "1 GB" : "\(model.largeFileMinMB) MB") · \(model.formatBytes(model.largeScanProgress.matchingBytes)) (\(model.largeScanProgress.filesChecked.formatted()) checked · \(duration))")
                            .font(theme.monoFont(12, weight: .medium))
                            .foregroundStyle(theme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if model.largeScanProgress.isRunning {
                            Text(compactDisplayPath(model.largeScanProgress.currentPath))
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(minWidth: 48, maxWidth: .infinity, alignment: .leading)
                                .layoutPriority(-1)
                        } else {
                            if model.largeScanFailed || model.largeScanWasStopped {
                                Text(model.largeScanFailed ? "Folder unavailable" : "Stopped")
                                    .font(theme.monoFont(11, weight: .medium))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            } else if !model.largeFilesAreCurrent, let saved = model.screenCachedAt["files_large"] {
                                Text("Saved \(saved.formatted(date: .abbreviated, time: .shortened))")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                    .lineLimit(1)
                            } else if model.largeFilesAreCurrent {
                                Text("Complete")
                                    .font(theme.monoFont(11, weight: .medium))
                                    .foregroundStyle(theme.success)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            Spacer(minLength: 6)
                        }

                        ThemedMenuPicker(
                            selection: model.largeScanRoot,
                            options: scopeMenuOptions(volumes: model.mountedVolumes),
                            icon: "externaldrive",
                            fallbackLabel: fallbackScopeLabel(model.largeScanRoot),
                            width: 176
                        ) { path in
                            model.startLargeFileScan(root: path)
                        }

                        SecondaryActionButton(title: "Folder…", icon: "folder") {
                            model.pickFolder(title: "Choose folder to scan for large files") { path in
                                model.startLargeFileScan(root: path)
                            }
                        }

                        ThemedMenuPicker(
                            selection: model.largeFileMinMB,
                            options: Self.minSizeOptions,
                            fallbackLabel: "≥ \(model.largeFileMinMB) MB",
                            width: 116
                        ) { minMB in
                            model.largeFileMinMB = minMB
                            model.startLargeFileScan()
                        }

                        SecondaryActionButton(
                            title: model.largeScanProgress.isRunning ? "Stop" : "Scan",
                            icon: model.largeScanProgress.isRunning ? "stop.fill" : "magnifyingglass"
                        ) {
                            if model.largeScanProgress.isRunning {
                                model.stopLargeFileScan()
                            } else {
                                model.startLargeFileScan()
                            }
                        }
                    }

                    Divider().overlay(theme.borderSubtle)

                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted)
                                .allowsHitTesting(false)
                            TextField("Filter large files…", text: $searchQuery)
                                .textFieldStyle(.plain)
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textPrimary)
                                .focused($isSearchFocused)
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
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .clickToType()
                        .inputChrome(fill: theme.isDark ? theme.canvas : theme.elevated.opacity(0.65), border: theme.panelBorder)
                        .frame(width: 210)

                        ThemedSegmentedControl(
                            selection: model.largeFileCategory,
                            options: Self.categoryOptions
                        ) { model.setLargeFileCategory($0) }

                        Spacer(minLength: 6)

                        if !model.largeFiles.isEmpty {
                            Text(hasActiveFilter || files.count != model.largeFiles.count ? "\(files.count) of \(model.largeFiles.count)" : "\(files.count) files")
                                .font(theme.monoFont(11))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }

            HStack(spacing: 14) {
                SurfacePanel(padding: 10) {
                    if files.isEmpty {
                        VStack(spacing: 10) {
                            Spacer()
                            if model.largeScanProgress.isRunning && model.largeFiles.isEmpty {
                                ProgressView()
                                Text("Scanning \(compactDisplayPath(model.largeScanRoot)) for files ≥ \(model.largeFileMinMB) MB…")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                            } else if hasActiveFilter && !model.largeFiles.isEmpty {
                                Text("No large files match the current filter.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                                SecondaryActionButton(title: "Clear Filters", icon: "xmark") {
                                    searchQuery = ""
                                    model.setLargeFileCategory("all")
                                }
                            } else if !model.largeFilesAreCurrent {
                                Text(model.largeScanFailed ? "Check folder access and scan again." : "Scan to check this folder for large files.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                            } else {
                                Text("No files ≥ \(model.largeFileMinMB) MB found in \(compactDisplayPath(model.largeScanRoot)).")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                                PrimaryActionButton(title: "Start Large File Scan", icon: "magnifyingglass") { model.startLargeFileScan() }
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(spacing: 6) {
                                    ForEach(files) { item in
                                        let active = item.id == selectedFile?.id
                                        Button { selectedId = item.id } label: {
                                            VStack(spacing: 0) {
                                                HStack(spacing: 10) {
                                                    FileIcon(path: item.path, size: 24)
                                                        .frame(width: 22, height: 22)
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(item.name)
                                                            .font(theme.bodyFont(13, weight: .semibold))
                                                            .foregroundStyle(theme.textPrimary)
                                                            .lineLimit(1)
                                                            .truncationMode(.middle)
                                                        Text(compactDisplayPath(item.path))
                                                            .font(theme.monoFont(11))
                                                            .foregroundStyle(theme.textMuted)
                                                            .lineLimit(1)
                                                            .truncationMode(.middle)
                                                    }
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    Text(model.formatBytes(item.bytes))
                                                        .font(theme.monoFont(12.5, weight: .medium))
                                                        .foregroundStyle(active ? theme.accent : theme.textPrimary)
                                                        .lineLimit(1)
                                                        .fixedSize(horizontal: true, vertical: false)
                                                }
                                                .padding(.horizontal, 12)
                                                .padding(.top, 9)
                                                .padding(.bottom, 7)

                                                // Crisp 2 pt proportional heat rail (pure vector Shape, zero Canvas/Metal pool)
                                                ZStack(alignment: .leading) {
                                                    Rectangle()
                                                        .fill(theme.meterTrack.opacity(0.75))
                                                    ProportionalBarShape(
                                                        fraction: max(0.03, Double(item.bytes) / Double(peakBytes)),
                                                        minWidth: 6,
                                                        cornerRadius: 0
                                                    )
                                                    .fill(active ? theme.accent : theme.borderStrong)
                                                }
                                                .frame(height: 2)
                                            }
                                            .background(
                                                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                                    .fill(active ? theme.accent.opacity(theme.isDark ? 0.14 : 0.08) : (theme.isDark ? theme.canvas.opacity(0.6) : theme.surface))
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                                    .strokeBorder(active ? theme.accent : theme.panelBorder, lineWidth: active ? (theme.isHighContrast ? 1.5 : 1.2) : 1)
                                            )
                                        }
                                        .buttonStyle(.wholeArea)
                                        .id(item.id)
                                    }
                                }
                            }
                            .onChange(of: selectedId) { _, nextId in
                                if let nextId {
                                    proxy.scrollTo(nextId)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                SurfacePanel(elevated: true, padding: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let cur = selectedFile {
                            HStack {
                                Spacer()
                                FileIcon(path: cur.path, size: 72)
                                    .frame(width: 72, height: 72)
                                Spacer()
                            }
                            Text(cur.name).font(theme.displayFont(16, weight: .bold)).foregroundStyle(theme.textPrimary).lineLimit(2)
                            VStack(spacing: theme.spaceSm) {
                                metaLine("Size", model.formatBytes(cur.bytes))
                                metaLine("Kind", cur.kind)
                                metaLine("Modified", cur.modifiedLabel)
                                metaLine("Path", compactDisplayPath(cur.path))
                            }
                            if request != nil && checkedRequest == request && removal == nil {
                                HStack(spacing: 6) {
                                    Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(theme.warning)
                                    Text("Protected, unavailable or changed. Scan again to verify.")
                                        .font(theme.bodyFont(11.5))
                                        .foregroundStyle(theme.textMuted)
                                }
                            }
                            Spacer()
                        } else {
                            Spacer()
                            VStack(spacing: 6) {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .font(.system(size: 26))
                                    .foregroundStyle(theme.textMuted)
                                Text("Select a file to inspect metadata.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            Spacer()
                        }

                        VStack(spacing: theme.spaceSm) {
                            HStack(spacing: theme.spaceSm) {
                                SecondaryActionButton(title: "Quick Look", icon: "eye", disabled: selectedFile == nil) {
                                    if let cur = selectedFile {
                                        quickLookURL = URL(fileURLWithPath: cur.path)
                                    }
                                }
                                SecondaryActionButton(title: "Reveal in Finder", icon: "folder", disabled: selectedFile == nil) {
                                    if let cur = selectedFile {
                                        NSWorkspace.shared.selectFile(cur.path, inFileViewerRootedAtPath: "")
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            HStack {
                                Text(!model.largeFilesAreCurrent ? "Scan to verify" : request != checkedRequest ? "Checking file…" : "Space to Quick Look")
                                    .font(theme.monoFont(10.5))
                                    .foregroundStyle(theme.textMuted)
                                Spacer()
                                PrimaryActionButton(
                                    title: model.isDryRunMode ? "Preview Trash" : "Move to Trash",
                                    icon: model.isDryRunMode ? "eye" : "trash",
                                    disabled: removal == nil
                                ) {
                                    guard let removal else { return }
                                    if removal.request.preview {
                                        model.trashSinglePath(removal)
                                    } else {
                                        pendingRemoval = removal
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: 340)
            }
        }
        .padding(18)
        .task(id: request) {
            pendingRemoval = nil
            verifiedRemoval = nil
            checkedRequest = nil
            guard let request else { return }
            let verified = await request.prepare()
            guard !Task.isCancelled else { return }
            verifiedRemoval = verified
            checkedRequest = request
        }
        .confirmationDialog(
            "Move to Trash?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            presenting: pendingRemoval
        ) { plan in
            Button("Move to Trash", role: .destructive) {
                guard plan.request == request else { return }
                model.trashSinglePath(plan)
            }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text("\(plan.request.item.path) · \(model.formatBytes(plan.request.item.bytes))")
        }
        .quickLookPreview($quickLookURL)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard !isSearchFocused, let cur = selectedFile else { return .ignored }
            let target = URL(fileURLWithPath: cur.path)
            quickLookURL = (quickLookURL == target) ? nil : target
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !isSearchFocused, !files.isEmpty else { return .ignored }
            stepFileSelection(delta: -1, in: files)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !isSearchFocused, !files.isEmpty else { return .ignored }
            stepFileSelection(delta: 1, in: files)
            return .handled
        }
    }

    private func metaLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(theme.bodyFont(12)).foregroundStyle(theme.textMuted)
            Spacer()
            Text(value).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary).lineLimit(1).truncationMode(.middle)
        }
    }
}

// MARK: - Screen 04: Files -> Duplicates (Live Two-Phase SHA-256 Cluster Studio)

struct DuplicatesStudioScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var savedGroup: DuplicateCluster?
    @State private var missingGroupID: String?
    @State private var pendingRemoval: DuplicateRemoval?
    @State private var quickLookURL: URL? = nil

    private static let minSizeOptions: [ThemedMenuOption<Int>] = [
        ThemedMenuOption(value: 200, label: "≥ 200 KB"),
        ThemedMenuOption(value: 1024, label: "≥ 1 MB"),
        ThemedMenuOption(value: 10240, label: "≥ 10 MB"),
    ]

    private static let keepRuleOptions: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: "newest", label: "Keep Newest"),
        ThemedMenuOption(value: "oldest", label: "Keep Oldest"),
        ThemedMenuOption(value: "shortest", label: "Shortest Path"),
    ]

    private var toolbarStatusText: String {
        if model.isRestoringDuplicates { return "Loading saved results…" }
        if model.duplicatePageBusy || model.duplicateScanFailed { return model.duplicateScanProgressText }
        if !model.hasCurrentDuplicateResult, !model.duplicateClusters.isEmpty,
           let saved = model.screenCachedAt["files_duplicates"] {
            return "Saved \(saved.formatted(date: .abbreviated, time: .shortened))"
        }
        if !model.duplicateScanProgressText.isEmpty && model.totalDuplicateClusterCount == 0 {
            return model.duplicateScanProgressText
        }
        return "Scope: \(compactDisplayPath(model.duplicateScanRoot))"
    }

    private func stepClusterSelection(delta: Int) {
        let clusters = model.duplicateClusters
        guard !clusters.isEmpty else { return }
        let curIndex = model.selectedDuplicateClusterId.flatMap { id in clusters.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIndex = min(clusters.count - 1, max(0, curIndex + delta))
        model.selectedDuplicateClusterId = clusters[nextIndex].id
    }

    var body: some View {
        let clusters = model.duplicateClusters
        let selection = model.selectedDuplicateClusterId.flatMap { id in clusters.first(where: { $0.id == id }) } ?? clusters.first
        let savedID = selection?.savedCopyCount == nil ? nil : selection?.id
        let selectedCluster = savedID == nil ? selection : (savedGroup?.id == savedID ? savedGroup : nil)
        VStack(spacing: 14) {
            // Full-width top toolbar bar above 2-pane split (prevents wrapping inside narrow left rail)
            SurfacePanel(padding: theme.spaceMd) {
                HStack(spacing: 10) {
                        Circle()
                            .fill(model.duplicatePageBusy ? theme.accent : (model.hasCurrentDuplicateResult && model.totalDuplicateClusterCount > 0 ? theme.success : theme.textMuted))
                            .frame(width: 7, height: 7)

                        if model.totalDuplicateClusterCount > 0 {
                            HStack(spacing: 6) {
                                Text(model.formatBytes(model.totalDuplicateWastedBytes))
                                    .font(theme.numericFont(14, weight: .bold))
                                    .foregroundStyle(theme.accent)
                                Text(model.canRemoveDuplicates ? "reclaimable" : "estimated")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textMuted)
                                Text("·")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                                Text("\(model.totalDuplicateClusterCount) groups")
                                    .font(theme.numericFont(12.5, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Text("·")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                            }
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(toolbarStatusText)
                            .font(theme.monoFont(11.5, weight: .medium))
                            .foregroundStyle(model.totalDuplicateClusterCount > 0 ? theme.textMuted : theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        ThemedMenuPicker(
                            selection: model.duplicateScanRoot,
                            options: scopeMenuOptions(volumes: model.mountedVolumes),
                            icon: "externaldrive",
                            fallbackLabel: fallbackScopeLabel(model.duplicateScanRoot),
                            width: 176
                        ) { path in
                            model.startDuplicateScan(root: path)
                        }

                        SecondaryActionButton(title: "Folder…", icon: "folder") {
                            model.pickFolder(title: "Choose folder to scan for duplicates") { path in
                                model.startDuplicateScan(root: path)
                            }
                        }

                        ThemedMenuPicker(
                            selection: model.duplicateMinKB,
                            options: Self.minSizeOptions,
                            fallbackLabel: duplicateMinSizeLabel(model.duplicateMinKB),
                            width: 116
                        ) { minKB in
                            model.setDuplicateMinKB(minKB)
                            model.startDuplicateScan()
                        }

                        SecondaryActionButton(
                            title: model.duplicatePageBusy ? "Stop" : "Scan",
                            icon: model.duplicatePageBusy ? "stop.fill" : "magnifyingglass"
                        ) {
                            if model.duplicatePageBusy {
                                model.cancelDuplicateScan()
                            } else {
                                model.startDuplicateScan()
                            }
                        }
                }
            }

            HStack(spacing: 14) {
                SurfacePanel(rail: true, padding: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("DUPLICATES")
                                .font(theme.monoFont(11, weight: .medium))
                                .foregroundStyle(theme.textMuted)
                            Spacer()
                            if model.duplicatePageBusy {
                                Text(model.isRestoringDuplicates ? "Loading…" : "Scanning…")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.accent)
                            } else if !model.duplicateClusters.isEmpty {
                                Text(model.canRemoveDuplicates ? "By wasted space" : "Previous results")
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(theme.textMuted)
                            }
                        }

                        if model.duplicatePageBusy && model.duplicateClusters.isEmpty {
                            Text(model.isRestoringDuplicates ? "Loading saved results…" : "Checking files for matches…")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textMuted)
                                .padding(.top, theme.spaceXs)
                            Spacer()
                        } else if model.duplicateScanWasStopped && model.duplicateClusters.isEmpty {
                            Text("Scan stopped — click Scan to resume.")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textSecondary)
                                .padding(.top, theme.spaceXs)
                            Spacer()
                        } else if model.duplicateClusters.isEmpty && !model.hasCurrentDuplicateResult {
                            Text("Scan to check this folder for duplicates.")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textMuted)
                            Spacer()
                        } else if model.duplicateClusters.isEmpty {
                            Text("No exact SHA-256 duplicates \(duplicateMinSizeLabel(model.duplicateMinKB)) in \(compactDisplayPath(model.duplicateScanRoot)).")
                                .font(theme.bodyFont(12.5))
                                .foregroundStyle(theme.textMuted)
                            Spacer()
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView {
                                    LazyVStack(spacing: theme.spaceSm) {
                                        ForEach(model.duplicateClusters) { c in
                                            let active = c.id == selection?.id
                                            Button { model.selectedDuplicateClusterId = c.id } label: {
                                                HStack(spacing: 10) {
                                                    if let samplePath = c.copies.first?.path {
                                                        FileIcon(path: samplePath, size: 24)
                                                            .frame(width: 22, height: 22)
                                                    }
                                                    VStack(alignment: .leading, spacing: 3) {
                                                        Text(c.name)
                                                            .font(theme.bodyFont(13, weight: .semibold))
                                                            .foregroundStyle(theme.textPrimary)
                                                            .lineLimit(1)
                                                            .truncationMode(.middle)
                                                        Text("\(c.copyCount) copies · \(model.formatBytes(c.wastedBytes)) wasted")
                                                            .font(theme.monoFont(11))
                                                            .foregroundStyle(active ? theme.accent : theme.textMuted)
                                                    }
                                                    Spacer(minLength: 0)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(11)
                                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(active ? theme.elevated : theme.canvas.opacity(0.6)))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: theme.radiusSm)
                                                        .strokeBorder(
                                                            active ? theme.accent : theme.panelBorder,
                                                            lineWidth: active ? (theme.isHighContrast ? 2 : 1.3) : (theme.isHighContrast ? 1.5 : 1)
                                                        )
                                                )
                                            }
                                            .buttonStyle(.wholeArea)
                                            .id(c.id)
                                        }
                                    }
                                }
                                .onChange(of: model.selectedDuplicateClusterId) { _, nextId in
                                    if let nextId {
                                        proxy.scrollTo(nextId)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: 330)

                SurfacePanel(padding: 18) {
                    if let cur = selectedCluster, let keepId = model.keptCopyId(in: cur) {
                        let removalCount = cur.copies.count - 1
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: theme.spaceMd) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cur.name)
                                        .font(theme.displayFont(18, weight: .bold))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(model.formatBytes(cur.eachBytes)) each · \(model.hasCurrentDuplicateResult ? "SHA-256 verified identical" : "Awaiting verification")").font(theme.monoFont(11.5)).foregroundStyle(theme.textMuted)
                                }
                                Spacer()
                                ThemedSegmentedControl(selection: model.dupRule, options: Self.keepRuleOptions) {
                                    model.dupRule = $0
                                }
                            }

                            ScrollView {
                                LazyVStack(spacing: theme.spaceSm) {
                                    ForEach(cur.copies) { copy in
                                        let kept = copy.id == keepId
                                        HStack(spacing: theme.spaceMd) {
                                            Image(systemName: kept ? "lock.shield.fill" : "checkmark.square.fill")
                                                .font(.system(size: kept ? 14 : 13.5, weight: .medium))
                                                .foregroundStyle(kept ? theme.success : theme.accent)
                                                .frame(width: 18)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(compactDisplayPath(copy.path))
                                                    .font(theme.monoFont(11.5))
                                                    .foregroundStyle(theme.textPrimary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Text("Modified \(copy.modifiedLabel)")
                                                    .font(theme.bodyFont(11))
                                                    .foregroundStyle(kept ? theme.textMuted : theme.textSecondary)
                                            }
                                            Spacer()
                                            if kept {
                                                Text("Kept")
                                                    .font(theme.monoFont(11, weight: .medium))
                                                    .foregroundStyle(theme.textPrimary)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 3)
                                                    .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.soft(.success)))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: theme.badgeRadius)
                                                            .strokeBorder(theme.isHighContrast ? theme.success : Color.clear, lineWidth: 1)
                                                    )
                                            }
                                            Button {
                                                quickLookURL = URL(fileURLWithPath: copy.path)
                                            } label: {
                                                Image(systemName: "eye")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(theme.textSecondary)
                                                    .frame(width: 24, height: 24)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.wholeArea)
                                            .help("Quick Look copy")
                                        }
                                        .padding(theme.spaceMd)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusMd).fill(kept ? theme.canvas : theme.soft(.accent)))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: theme.radiusMd)
                                                .strokeBorder(
                                                    kept ? theme.panelBorder : theme.accent.opacity(theme.isHighContrast ? 0.95 : 0.45),
                                                    lineWidth: theme.isHighContrast ? 1.5 : 1
                                                )
                                        )
                                    }
                                }
                            }

                            HStack(spacing: 10) {
                                Text(model.canRemoveDuplicates
                                    ? "\(removalCount) selected · \(model.formatBytes(cur.wastedBytes)) estimated"
                                    : model.isVerifyingRemoval ? "Verifying copies…" : model.duplicatePageBusy ? "Checking files…" : "Scan to verify copies")
                                    .font(theme.monoFont(12))
                                    .foregroundStyle(theme.textSecondary)
                                Spacer()
                                SecondaryActionButton(title: "Quick Look", icon: "eye", disabled: cur.copies.isEmpty) {
                                    if let sample = cur.copies.first {
                                        quickLookURL = URL(fileURLWithPath: sample.path)
                                    }
                                }
                                PrimaryActionButton(
                                    title: model.isDryRunMode ? "Preview Remove" : "Trash \(removalCount) Copies",
                                    icon: model.isDryRunMode ? "eye" : "trash",
                                    disabled: removalCount == 0 || !model.canRemoveDuplicates
                                ) {
                                    guard let plan = model.duplicateRemoval(for: cur) else { return }
                                    if plan.preview {
                                        model.confirmDuplicateRemoval(plan)
                                    } else {
                                        pendingRemoval = plan
                                    }
                                }
                            }
                        }
                    } else {
                        VStack(spacing: 10) {
                            Spacer()
                            if let savedID {
                                if missingGroupID == savedID {
                                    Text("Saved copies unavailable. Scan to refresh.")
                                        .foregroundStyle(theme.textSecondary)
                                } else {
                                    ProgressView("Loading saved copies…")
                                }
                            } else if model.duplicatePageBusy {
                                ProgressView()
                                Text(model.isRestoringDuplicates ? "Loading saved results…" : model.duplicateScanProgressText)
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                            } else if model.duplicateScanWasStopped {
                                Text("Scan stopped — click Scan to resume.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textSecondary)
                            } else {
                                Text("Run a two-phase SHA-256 scan to compare exact duplicate clusters.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textMuted)
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(18)
        .task(id: savedID) {
            savedGroup = nil
            missingGroupID = nil
            guard let savedID, let selection else { return }
            let detail = await model.savedDuplicateGroup(selection)
            guard !Task.isCancelled else { return }
            savedGroup = detail
            if detail == nil { missingGroupID = savedID }
        }
        .quickLookPreview($quickLookURL)
        .confirmationDialog(
            "Move duplicate copies to Trash?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { plan in
            Button("Move \(plan.group.copies.count - 1) Copies to Trash", role: .destructive) {
                guard selectedCluster?.id == plan.group.id else { return }
                model.confirmDuplicateRemoval(plan)
            }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text("Keep \(plan.keeper.path). FerroDisk will verify the other copies before moving them.")
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let sample = selectedCluster?.copies.first else { return .ignored }
            let target = URL(fileURLWithPath: sample.path)
            quickLookURL = (quickLookURL == target) ? nil : target
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !model.duplicateClusters.isEmpty else { return .ignored }
            stepClusterSelection(delta: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !model.duplicateClusters.isEmpty else { return .ignored }
            stepClusterSelection(delta: 1)
            return .handled
        }
    }
}

// MARK: - Screen 05: Storage -> Disk Sunburst (Live Interactive Drill-Down)

struct SunburstArc: Identifiable, Sendable {
    let slice: FolderSlice
    let index: Int
    let startOffsetDeg: Double // [0, 360) clockwise from 12 o'clock
    let endOffsetDeg: Double
    let fraction: Double

    var id: String { slice.id }
}

private struct SunburstWedgeShape: Shape {
    let startOffsetDeg: Double
    let endOffsetDeg: Double
    let innerRatio: CGFloat
    let outerRatio: CGFloat
    let outerExpand: CGFloat

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseOuter = min(rect.width, rect.height) * 0.44
        let rOuter = baseOuter * outerRatio + outerExpand
        let rInner = baseOuter * innerRatio
        guard rOuter > rInner else { return Path() }

        let gap = min(1.8, (endOffsetDeg - startOffsetDeg) * 0.18)
        let start = Angle.degrees(startOffsetDeg - 90.0)
        let end = Angle.degrees(endOffsetDeg - 90.0 - gap)

        var path = Path()
        path.addArc(center: center, radius: rOuter, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: center, radius: rInner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

private struct SunburstCenterHubShape: Shape {
    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let baseOuter = min(rect.width, rect.height) * 0.44
        let rHub = max(0, baseOuter * 0.44 - 4)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return Path(ellipseIn: CGRect(x: center.x - rHub, y: center.y - rHub, width: rHub * 2, height: rHub * 2))
    }
}

enum SunburstHitResult: Sendable {
    case wedge(SunburstArc)
    case centerHub
    case outside
}

private struct SunburstBreadcrumbSegment: Identifiable, Hashable {
    let id: String
    let label: String
    let path: String
}

private struct SunburstBreadcrumbChip: View {
    @Environment(\.uiTheme) private var theme
    let segment: SunburstBreadcrumbSegment
    let isCurrent: Bool
    let action: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        Button {
            guard !isCurrent else { return }
            action()
        } label: {
            Text(segment.label)
                .font(theme.monoFont(11.5, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? theme.textPrimary : (isHovered ? theme.textPrimary : theme.textSecondary))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                        .fill(isCurrent ? theme.elevated : (isHovered ? theme.elevated : theme.surface))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                        .strokeBorder(
                            isCurrent ? theme.accent.opacity(theme.isHighContrast ? 1.0 : 0.65) : (isHovered ? theme.controlBorder : theme.panelBorder),
                            lineWidth: (isCurrent && theme.isHighContrast) ? 1.5 : 1
                        )
                )
        }
        .buttonStyle(.wholeArea)
        .onHover { isHovered = $0 }
        .allowsHitTesting(!isCurrent)
    }
}

/// Rendering and hit testing consume the same immutable snapshot, including during pointer movement.
struct SunburstChart: Sendable {
    let topSlices: [FolderSlice]
    let totalBytes: Int64
    let totalFiles: Int64
    let totalDirectories: Int64
    let arcs: [SunburstArc]

    init(slices: [FolderSlice]) {
        var bytes: Int64 = 0
        var files: Int64 = 0
        var directories: Int64 = 0
        for slice in slices {
            bytes += slice.bytes
            files += slice.fileCount
            directories += slice.dirCount + (slice.isDirectory ? 1 : 0)
        }
        totalBytes = bytes
        totalFiles = files
        totalDirectories = directories
        topSlices = Array(slices.prefix(8))

        let shownBytes = Double(max(1, topSlices.reduce(0) { $0 + $1.bytes }))
        let minimum = 6.0
        let available = 360.0 - minimum * Double(topSlices.count)
        var cursor = 0.0
        var result: [SunburstArc] = []
        for (index, slice) in topSlices.enumerated() {
            let sweep = minimum + Double(slice.bytes) / shownBytes * available
            let end = index == topSlices.count - 1 ? 360.0 : min(360.0, cursor + sweep)
            result.append(SunburstArc(
                slice: slice, index: index, startOffsetDeg: cursor, endOffsetDeg: end,
                fraction: Double(slice.bytes) / Double(max(1, bytes))
            ))
            cursor = end
        }
        arcs = result
    }

    func hitTest(point: CGPoint, in size: CGSize) -> SunburstHitResult {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let radius = hypot(dx, dy)
        let rOuter = min(size.width, size.height) * 0.44
        let rInner = rOuter * 0.44

        if radius < rInner {
            return .centerHub
        }
        if radius > rOuter + 6 {
            return .outside
        }

        // Convert screen coordinates (y downward) to clockwise degrees from 12 o'clock [0, 360).
        let rawDeg = atan2(dy, dx) * 180.0 / .pi
        var clockwiseFromTop = rawDeg + 90.0
        if clockwiseFromTop < 0 { clockwiseFromTop += 360.0 }

        for arc in arcs {
            if clockwiseFromTop >= arc.startOffsetDeg && clockwiseFromTop < arc.endOffsetDeg {
                return .wedge(arc)
            }
        }
        return .outside
    }
}

struct DiskSunburstScreen: View {
    let model: FerroAppModel

    var body: some View {
        InteractiveSunburst(model: model, chart: SunburstChart(slices: model.sunburstSlices))
    }
}

private struct InteractiveSunburst: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let chart: SunburstChart
    @State private var selectedSliceId: String? = nil
    @State private var hoveredSliceId: String? = nil
    @State private var hoveredCenterHub: Bool = false
    @State private var hoverLocation: CGPoint? = nil

    private var breadcrumbSegments: [SunburstBreadcrumbSegment] {
        let std = URL(fileURLWithPath: model.sunburstRoot).standardizedFileURL.path
        var segments: [SunburstBreadcrumbSegment] = [
            SunburstBreadcrumbSegment(id: "/", label: "/", path: "/"),
        ]
        guard std != "/" else { return segments }
        var running = ""
        for part in std.split(separator: "/") {
            running += "/\(part)"
            segments.append(SunburstBreadcrumbSegment(id: running, label: String(part), path: running))
        }
        return segments
    }

    private var activeFocusArc: SunburstArc? {
        chart.arcs.first { $0.id == (hoveredSliceId ?? selectedSliceId) }
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        switch chart.hitTest(point: location, in: size) {
        case .wedge(let arc):
            if selectedSliceId == arc.slice.id && arc.slice.isDirectory {
                selectedSliceId = nil
                hoveredSliceId = nil
                model.analyzeSunburst(at: arc.slice.path)
            } else {
                selectedSliceId = arc.slice.id
            }
        case .centerHub:
            if model.sunburstRoot != "/" {
                let parent = URL(fileURLWithPath: model.sunburstRoot).deletingLastPathComponent().path
                selectedSliceId = nil
                hoveredSliceId = nil
                model.analyzeSunburst(at: parent)
            }
        case .outside:
            selectedSliceId = nil
        }
    }

    var body: some View {
        VStack(spacing: theme.spaceMd) {
            HStack(spacing: theme.spaceSm) {
                if model.sunburstRoot != "/" {
                    SecondaryActionButton(title: "Up", icon: "chevron.up") {
                        let parent = URL(fileURLWithPath: model.sunburstRoot).deletingLastPathComponent().path
                        selectedSliceId = nil
                        hoveredSliceId = nil
                        hoverLocation = nil
                        model.analyzeSunburst(at: parent)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        let segments = breadcrumbSegments
                        ForEach(Array(segments.enumerated()), id: \.element.id) { idx, seg in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(theme.textMuted)
                            }
                            SunburstBreadcrumbChip(
                                segment: seg,
                                isCurrent: idx == segments.count - 1
                            ) {
                                selectedSliceId = nil
                                hoveredSliceId = nil
                                hoverLocation = nil
                                model.analyzeSunburst(at: seg.path)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if model.isAnalyzingSunburst && !chart.topSlices.isEmpty {
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 6, height: 6)
                }
                ThemedMenuPicker(
                    selection: model.sunburstRoot,
                    options: scopeMenuOptions(volumes: model.mountedVolumes),
                    icon: "externaldrive",
                    fallbackLabel: fallbackScopeLabel(model.sunburstRoot),
                    width: 176
                ) { path in
                    selectedSliceId = nil
                    hoveredSliceId = nil
                    hoverLocation = nil
                    model.analyzeSunburst(at: path)
                }
                SecondaryActionButton(title: "Folder…", icon: "folder") {
                    model.pickFolder(title: "Analyze folder in Disk Sunburst") { path in
                        selectedSliceId = nil
                        hoveredSliceId = nil
                        hoverLocation = nil
                        model.analyzeSunburst(at: path)
                    }
                }
                SecondaryActionButton(
                    title: model.isAnalyzingSunburst ? "Stop" : "Rescan",
                    icon: model.isAnalyzingSunburst ? "stop.fill" : "arrow.clockwise"
                ) {
                    if model.isAnalyzingSunburst {
                        model.stopSunburstAnalysis()
                    } else {
                        model.analyzeSunburst(at: model.sunburstRoot, forceRescan: true)
                    }
                }
            }

            HStack(spacing: 18) {
                SurfacePanel(padding: 20) {
                    GeometryReader { geo in
                        let arcs = chart.arcs
                        ZStack {
                            if model.isAnalyzingSunburst && arcs.isEmpty {
                                VStack(spacing: 10) {
                                    ProgressView()
                                    Text("Streaming directory sizes…")
                                        .font(theme.bodyFont(12.5))
                                        .foregroundStyle(theme.textSecondary)
                                }
                            } else if arcs.isEmpty {
                                Text("No accessible entries in this folder.")
                                    .font(theme.bodyFont(13))
                                    .foregroundStyle(theme.textMuted)
                            } else {
                                // Pure vector Shape wedges (zero Canvas / zero Metal offscreen pool app-wide)
                                ZStack {
                                    if hoveredCenterHub && model.sunburstRoot != "/" {
                                        SunburstCenterHubShape()
                                            .fill(theme.elevated.opacity(0.85))
                                    }

                                    ForEach(arcs) { arc in
                                        let isSelected = (selectedSliceId ?? arcs.first?.id) == arc.id
                                        let isHovered = hoveredSliceId == arc.id
                                        let isHot = isHovered || (hoveredSliceId == nil && isSelected)
                                        // The folder list repeats each color beside its name and size.
                                        let fill = theme.chartSeries(arc.index)
                                        let innerFill: Color = isHot
                                            ? fill.opacity(0.52)
                                            : theme.elevated.opacity(isSelected ? 0.95 : 0.78)

                                        SunburstWedgeShape(
                                            startOffsetDeg: arc.startOffsetDeg,
                                            endOffsetDeg: arc.endOffsetDeg,
                                            innerRatio: 0.72,
                                            outerRatio: 1.0,
                                            outerExpand: isHot ? 5 : 0
                                        )
                                        .fill(fill)
                                        .overlay(
                                            SunburstWedgeShape(
                                                startOffsetDeg: arc.startOffsetDeg,
                                                endOffsetDeg: arc.endOffsetDeg,
                                                innerRatio: 0.72,
                                                outerRatio: 1.0,
                                                outerExpand: isHot ? 5 : 0
                                            )
                                            .stroke(theme.canvas, lineWidth: 2)
                                        )

                                        SunburstWedgeShape(
                                            startOffsetDeg: arc.startOffsetDeg,
                                            endOffsetDeg: arc.endOffsetDeg,
                                            innerRatio: 0.44,
                                            outerRatio: 0.72,
                                            outerExpand: -4
                                        )
                                        .fill(innerFill)
                                        .overlay(
                                            SunburstWedgeShape(
                                                startOffsetDeg: arc.startOffsetDeg,
                                                endOffsetDeg: arc.endOffsetDeg,
                                                innerRatio: 0.44,
                                                outerRatio: 0.72,
                                                outerExpand: -4
                                            )
                                            .stroke(theme.canvas, lineWidth: 2)
                                        )
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let loc):
                                        hoverLocation = loc
                                        switch chart.hitTest(point: loc, in: geo.size) {
                                        case .wedge(let arc):
                                            hoveredSliceId = arc.slice.id
                                            hoveredCenterHub = false
                                        case .centerHub:
                                            hoveredSliceId = nil
                                            hoveredCenterHub = true
                                        case .outside:
                                            hoveredSliceId = nil
                                            hoveredCenterHub = false
                                        }
                                    case .ended:
                                        hoveredSliceId = nil
                                        hoveredCenterHub = false
                                        hoverLocation = nil
                                    }
                                }
                                .gesture(
                                    SpatialTapGesture().onEnded { value in
                                        handleTap(at: value.location, in: geo.size)
                                    }
                                )

                                // Center Hub Telemetry (non-hit-testing so taps pass straight to hub/wedges)
                                VStack(spacing: 3) {
                                    if hoveredCenterHub && model.sunburstRoot != "/" {
                                        Image(systemName: "arrow.up.circle")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(theme.accent)
                                        Text("Parent Folder")
                                            .font(theme.bodyFont(11.5, weight: .semibold))
                                            .foregroundStyle(theme.textPrimary)
                                    } else if let arc = activeFocusArc {
                                        let focus = arc.slice
                                        let pct = Int((arc.fraction * 100.0).rounded())
                                        Text(model.formatBytes(focus.bytes))
                                            .font(theme.numericFont(19, weight: .bold))
                                            .foregroundStyle(theme.textPrimary)
                                        Text(focus.name)
                                            .font(theme.bodyFont(11.5, weight: .semibold))
                                            .foregroundStyle(theme.textSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: 132)
                                        Text(selectedSliceId == focus.id && focus.isDirectory ? "Click to open · \(pct)%" : "\(pct)% of folder")
                                            .font(theme.monoFont(10))
                                            .foregroundStyle(selectedSliceId == focus.id && focus.isDirectory ? theme.accent : theme.textMuted)
                                    } else {
                                        Text(model.formatBytes(chart.totalBytes))
                                            .font(theme.numericFont(20, weight: .bold))
                                            .foregroundStyle(theme.textPrimary)
                                        Text(
                                            model.isAnalyzingSunburst
                                                ? "streaming…"
                                                : (model.sunburstWasStopped
                                                    ? "stopped · partial"
                                                    : (model.sunburstBackedByLiveIndex ? "live index" : "analyzed"))
                                        )
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(model.sunburstBackedByLiveIndex ? theme.accent : theme.textMuted)
                                        if chart.totalFiles > 0 {
                                            Text(
                                                model.sunburstRestrictedCount > 0
                                                    ? "\(chart.totalFiles.formatted()) files · \(model.sunburstRestrictedCount) restricted"
                                                    : "\(chart.totalFiles.formatted()) files · \(chart.totalDirectories.formatted()) dirs"
                                            )
                                                .font(theme.monoFont(10))
                                                .foregroundStyle(theme.textMuted)
                                        }
                                    }
                                }
                                .allowsHitTesting(false)

                                // Floating themed wedge hover tooltip (name · size · %)
                                if hoveredSliceId != nil, let arc = activeFocusArc, let loc = hoverLocation {
                                    let hovered = arc.slice
                                    let rawPct = arc.fraction * 100.0
                                    let pctLabel = rawPct >= 1.0 ? "\(Int(rawPct.rounded()))%" : "<1%"
                                    let clampedX = min(max(loc.x, 118), max(118, geo.size.width - 118))
                                    let clampedY = loc.y < 52 ? loc.y + 30 : loc.y - 30

                                    HStack(spacing: 6) {
                                        Image(systemName: hovered.isDirectory ? "folder.fill" : "doc.fill")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.chartSeries(arc.index))
                                        Text(hovered.name)
                                            .font(theme.bodyFont(12, weight: .semibold))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: 140, alignment: .leading)
                                        Text("·")
                                            .font(theme.monoFont(11))
                                        Text(model.formatBytes(hovered.bytes))
                                            .font(theme.monoFont(11.5, weight: .medium))
                                        Text("· \(pctLabel)")
                                            .font(theme.monoFont(11, weight: .medium))
                                    }
                                    .foregroundStyle(theme.chartTooltipFg)
                                    .fixedSize(horizontal: true, vertical: true)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                            .fill(theme.chartTooltipBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                            .strokeBorder(theme.chartTooltipBorder, lineWidth: 1)
                                    )
                                    .shadow(color: theme.canvas.opacity(0.45), radius: 8, y: 3)
                                    .position(x: clampedX, y: clampedY)
                                    .allowsHitTesting(false)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: theme.spaceMd) {
                    SurfacePanel(rail: true, padding: theme.spaceMd) {
                        ScrollView {
                            LazyVStack(spacing: theme.spaceSm) {
                                ForEach(chart.arcs) { arc in
                                    let f = arc.slice
                                    let isSelected = (selectedSliceId ?? chart.topSlices.first?.id) == f.id
                                    let isHovered = hoveredSliceId == f.id
                                    let active = isHovered || (hoveredSliceId == nil && isSelected)
                                    let staged = model.stagedSunburstPaths.contains(f.path)
                                    HStack(spacing: theme.spaceSm) {
                                        Button {
                                            selectedSliceId = f.id
                                            if f.isDirectory {
                                                selectedSliceId = nil
                                                hoveredSliceId = nil
                                                model.analyzeSunburst(at: f.path)
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 5) {
                                                HStack {
                                                    Image(systemName: f.isDirectory ? "folder.fill" : "doc.fill")
                                                        .foregroundStyle(active ? theme.accent : theme.textSecondary)
                                                    Text(f.name)
                                                        .font(theme.bodyFont(13, weight: .semibold))
                                                        .foregroundStyle(theme.textPrimary)
                                                        .lineLimit(1)
                                                    Spacer()
                                                    Text(model.formatBytes(f.bytes))
                                                        .font(theme.monoFont(12))
                                                        .foregroundStyle(theme.textPrimary)
                                                }
                                                GeometryReader { geo in
                                                    ZStack(alignment: .leading) {
                                                        theme.meterShape.fill(theme.meterTrack)
                                                        theme.meterShape
                                                            .fill(theme.chartSeries(arc.index))
                                                            .frame(width: max(8, geo.size.width * CGFloat(Double(f.bytes) / Double(max(1, chart.topSlices.first?.bytes ?? 1)))))
                                                    }
                                                }
                                                .frame(height: 5)
                                            }
                                        }
                                        .buttonStyle(.wholeArea)

                                        Button {
                                            Task { await model.toggleSunburstStage(f) }
                                        } label: {
                                            Image(systemName: staged ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(staged ? theme.accent : theme.textMuted)
                                        }
                                        .buttonStyle(.wholeArea)
                                        .disabled(!model.canStageSunburst)
                                        .accessibilityLabel(staged ? "Unstage \(f.name)" : "Stage \(f.name)")
                                    }
                                    .padding(9)
                                    .background(
                                        RoundedRectangle(cornerRadius: theme.radiusSm)
                                            .fill(isHovered ? theme.elevated : (isSelected ? theme.elevated.opacity(0.75) : Color.clear))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: theme.radiusSm)
                                            .strokeBorder(active ? theme.accent : (isHovered ? theme.borderStrong : Color.clear), lineWidth: 1)
                                    )
                                    .onHover { hovering in
                                        if hovering {
                                            hoveredSliceId = f.id
                                        } else if hoveredSliceId == f.id {
                                            hoveredSliceId = nil
                                        }
                                    }
                                }
                            }
                        }
                    }

                    SunburstStagingBar(model: model)
                }
                .frame(width: 410)
            }
        }
        .padding(18)
    }
}

private struct SunburstStagingBar: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var pending: SunburstRemoval?

    private var detail: String {
        if model.isMovingSunburst { return "Moving items to Trash…" }
        if model.isStagingSunburst { return "Checking item…" }
        if model.isAnalyzingSunburst { return "Wait for the scan to finish." }
        if !model.canStageSunburst { return "Rescan to verify these items." }
        if model.stagedSunburstPaths.isEmpty { return "Select items using the checkboxes." }
        return model.isDryRunMode ? "Preview only" : "Review before moving to Trash."
    }

    var body: some View {
        let plan = model.sunburstConfirmation
        SurfacePanel(elevated: true, padding: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.stagedSunburstPaths.count) items staged")
                        .font(theme.monoFont(12, weight: .medium))
                        .foregroundStyle(theme.textPrimary)
                    Text(detail).font(theme.bodyFont(11)).foregroundStyle(theme.textMuted)
                }
                Spacer()
                PrimaryActionButton(
                    title: model.isDryRunMode ? "Preview Staged" : "Trash Staged",
                    icon: model.isDryRunMode ? "eye" : "trash",
                    disabled: plan == nil
                ) {
                    guard let plan else { return }
                    if plan.preview { model.trashStagedSunburst(plan) }
                    else { pending = plan }
                }
            }
        }
        .onChange(of: plan) { _, current in
            if pending != current { pending = nil }
        }
        .confirmationDialog(
            "Move staged items to Trash?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { approval in
            Button("Move to Trash", role: .destructive) { model.trashStagedSunburst(approval) }
            Button("Cancel", role: .cancel) {}
        } message: { approval in
            Text(approval.paths.joined(separator: "\n"))
        }
    }
}
