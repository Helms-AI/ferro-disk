import AppKit
import FerroDiskIdentity
import FerroDiskSentinel
import SwiftUI

@main
enum FerroDiskMain {
    @MainActor static func main() {
        if let alert = AppAlertPresenter.alert(in: CommandLine.arguments) {
            SystemNotification.deliver(alert)
        } else {
            FerroDiskApp.main()
        }
    }
}

struct FerroDiskApp: App {
    @State private var model = FerroAppModel(appearance: DiskAppearance(defaults: .standard))

    init() {
        ThemeFonts.registerBundledFonts()
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup(BuildIdentity.name) {
            FerroRootShell(model: model)
                .themed(model.theme)
                .frame(minWidth: 1080, minHeight: 680)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                }
                .onDisappear {
                    model.shutdown()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1220, height: 760)
    }
}

struct FerroRootShell: View {
    @Environment(\.uiTheme) private var theme
    @Bindable var model: FerroAppModel

    var body: some View {
        VStack(spacing: 0) {
            FerroDiskHeader(
                activePillar: model.activePillar,
                volumeName: model.volume.name,
                freeSpace: model.volume.isKnown ? model.formatBytes(model.volume.freeBytes) : nil,
                scanSummary: model.isAnyScanRunning ? model.activeScanSummary : nil,
                navigate: model.navigate
            )

            // Contextual Sub-Mode Strip (only for multi-view pillars)
            if let subTabs = subTabsForPillar(model.activePillar) {
                HStack(spacing: 6) {
                    ForEach(subTabs, id: \.screen) { tab in
                        let active = model.activeScreen == tab.screen
                        Button { model.navigate(tab.screen) } label: {
                            StateTheme(isSelected: active) { theme in
                                HStack(spacing: 5) {
                                    Text(tab.label)
                                        .font(theme.bodyFont(12.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                                    if tab.screen == "sentinel_proposals", model.sentinelPendingProposalCount > 0 {
                                        Text("\(model.sentinelPendingProposalCount)")
                                            .font(theme.monoFont(10, weight: .semibold))
                                            .foregroundStyle(theme.textPrimary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                ThemeCorners(theme.badgeRadius)
                                                    .fill(theme.soft(.accent))
                                            )
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(ThemeCorners(theme.buttonRadius).fill(theme.rowFill(active ? theme.elevated : Color.clear)))
                                .overlay(
                                    ThemeCorners(theme.buttonRadius)
                                        .strokeBorder(active && theme.isHighContrast ? theme.accent : Color.clear, lineWidth: theme.stateBorder(1.5))
                                )
                                .overlay(alignment: .bottom) {
                                    if active && !theme.isHighContrast {
                                        Rectangle().fill(theme.selectionMark).frame(height: 2).padding(.horizontal, 6)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.wholeArea)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .frame(height: theme.controlHeight(38))
                .background(theme.surface.opacity(theme.isHighContrast ? 1.0 : 0.6))
                .background(theme.canvas)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.panelBorder).frame(height: theme.isHighContrast ? 1.5 : 1)
                }
            }

            // Active Screen Stage
            Group {
                switch model.activeScreen {
                case "ai_core": AiCommandStudioScreen(model: model)
                case "storage_cleanup": StorageForgeScreen(model: model)
                case "storage_sunburst": DiskSunburstScreen(model: model)
                case "files_large": FileRadarScreen(model: model)
                case "files_duplicates": DuplicatesStudioScreen(model: model)
                case "system_processes": TelemetryDeckScreen(model: model)
                case "system_apps": AppVaultScreen(model: model)
                case "system_startup": StartupScreen(model: model)
                case "system_health": HealthMatrixScreen(model: model)
                case "sentinel_overview", "sentinel_profiles", "sentinel_proposals", "sentinel_playbooks", "sentinel_activity":
                    SentinelPillarStageScreen(model: model)
                case "activity_history": AuditTimelineScreen(model: model)
                default: StorageForgeScreen(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { [screen = model.activeScreen] in model.performance.appear(screen) }
            .onChange(of: model.activeScreen) { _, screen in model.performance.selectionChanged(screen) }
            .background(theme.canvas)
            .ferroScreenProgressOverlay(model.activeScreenProgress)
            .overlay(alignment: .bottomTrailing) {
                if let toast = model.statusToast {
                    ToastMessage(text: toast).environment(\.uiTheme, theme.overlay).padding(18)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $model.showPreferencesSheet) {
            PreferencesUtilitySheet(model: model)
                .onAppear { model.performance.appear("settings") }
                .themed(model.theme, isOverlay: true)
        }
    }

    private func subTabsForPillar(_ pillar: String) -> [(label: String, screen: String)]? {
        switch pillar {
        case "storage": return [("Deep Cleanup", "storage_cleanup"), ("Disk Sunburst", "storage_sunburst")]
        case "files": return [("Large Files", "files_large"), ("Duplicates", "files_duplicates")]
        case "system": return [("Processes", "system_processes"), ("Apps", "system_apps"), ("Startup", "system_startup"), ("Health", "system_health")]
        case "sentinel": return [("Overview", "sentinel_overview"), ("Jobs", "sentinel_profiles"), ("Suggestions", "sentinel_proposals"), ("Playbooks", "sentinel_playbooks"), ("Log", "sentinel_activity")]
        default: return nil
        }
    }
}

private struct ToastMessage: View {
    @Environment(\.uiTheme) private var theme
    let text: String

    var body: some View {
        let shape = ThemeCorners(theme.radiusMd)
        Text(text)
            .font(theme.bodyFont(12.5, weight: .medium))
            .foregroundStyle(theme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(shape.fill(theme.chosen.overlayBg ?? theme.elevated))
            .overlay(shape.strokeBorder(
                theme.chosen.overlayBorder ?? theme.accent.opacity(theme.isHighContrast ? 1.0 : 0.7), lineWidth: theme.borderWidth
            ))
            .themeShadow(.floating)
    }
}

struct FerroDiskHeader: View {
    @Environment(\.uiTheme) private var theme
    let activePillar: String
    let volumeName: String
    let freeSpace: String?
    let scanSummary: String?
    let navigate: (String) -> Void

    private static let height: CGFloat = 50

    var body: some View {
        // Equal flexible edges keep navigation centered even when the volume name is long.
        HStack(spacing: theme.spaceMd) {
            brand
                .padding(.leading, 80)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            navigation.fixedSize()

            HStack(spacing: theme.spaceSm) {
                status
                aiButton
                settingsButton
            }
            .padding(.trailing, 14)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: Self.height)
        .background(theme.surface)
        .background(WindowButtonAlignment(headerHeight: Self.height).allowsHitTesting(false))
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.panelBorder).frame(height: theme.isHighContrast ? 1.5 : 1)
        }
    }

    private var brand: some View {
        HStack(spacing: theme.spaceSm) {
            if let icon = ferroIconImage() {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .clipShape(ThemeCorners(theme.radius(upTo: 4)))
                    .accessibilityHidden(true)
            }
            HStack(spacing: 0) {
                Text("FERRO").foregroundStyle(theme.textPrimary)
                Text("DISK").foregroundStyle(theme.accent)
            }
            .font(theme.displayFont(13.5, weight: .regular))
            .tracking(1.1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(BuildIdentity.name)
        }
        .fixedSize()
    }

    private var navigation: some View {
        HStack(spacing: 2) {
            pillarButton("Storage", "storage", defaultScreen: "storage_cleanup")
            pillarButton("Files", "files", defaultScreen: "files_large")
            pillarButton("System", "system", defaultScreen: "system_processes")
            pillarButton("Sentinel", "sentinel", defaultScreen: "sentinel_overview")
            pillarButton("Activity", "activity", defaultScreen: "activity_history")
        }
        .padding(3)
        .background(ThemeCorners(theme.buttonRadius).fill(theme.canvas))
        .overlay(ThemeCorners(theme.buttonRadius).strokeBorder(theme.panelBorder, lineWidth: theme.hairline))
    }

    private func pillarButton(_ label: String, _ pillar: String, defaultScreen: String) -> some View {
        let active = activePillar == pillar
        let shape = ThemeCorners(max(0, theme.buttonRadius - 1))
        return Button { navigate(defaultScreen) } label: {
            StateTheme(isSelected: active) { theme in
                Text(label)
                    .font(theme.bodyFont(12.5, weight: .medium))
                    .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 26)
                    .background(theme.rowFill(active ? theme.elevated : .clear))
                    .overlay(alignment: .bottom) {
                        if active {
                            Rectangle().fill(theme.selectionMark).frame(height: 2)
                        }
                    }
                    .clipShape(shape)
                    .overlay {
                        if active && theme.isHighContrast {
                            shape.strokeBorder(theme.accent, lineWidth: theme.stateBorder(1.5))
                        }
                    }
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("pillar.\(pillar)")
    }

    private var status: some View {
        let volumeDescription = freeSpace.map { "\(volumeName) · \($0) free" } ?? "Disk space unavailable"
        return HStack(spacing: 6) {
            Circle()
                .fill(scanSummary != nil ? theme.accent : (freeSpace == nil ? theme.textMuted : theme.success))
                .frame(width: 7, height: 7)
            if let scanSummary {
                Text(scanSummary.isEmpty ? "Scanning…" : scanSummary)
            } else if let freeSpace {
                HStack(spacing: 0) {
                    Text(volumeName).truncationMode(.middle)
                    Text(" · \(freeSpace) free").fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(volumeDescription)
            } else {
                Text(volumeDescription)
            }
        }
        .font(theme.bodyFont(11.5, weight: .medium))
        .foregroundStyle(theme.textSecondary)
        .lineLimit(1)
        .help(volumeDescription)
    }

    private var aiButton: some View {
        let active = activePillar == "ai"
        let shape = ThemeCorners(theme.buttonRadius)
        return Button { navigate("ai_core") } label: {
            StateTheme(isEnabled: !active) { theme in
                HStack(spacing: 5) {
                    Text("◆")
                        .font(theme.bodyFont(10))
                        .foregroundStyle(active ? theme.accentFg : theme.accent)
                    Text("AI")
                        .font(theme.displayFont(11.5, weight: .regular))
                        .foregroundStyle(active ? theme.accentFg : theme.textPrimary)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(shape.fill(theme.rowFill(active ? theme.accent : theme.surface)))
                .overlay(shape.strokeBorder(active ? theme.accent : theme.panelBorder, lineWidth: theme.hairline))
            }
        }
        .buttonStyle(.wholeArea)
        .fixedSize()
        .accessibilityLabel("AI Core")
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("topbar.ai")
    }

    private var settingsButton: some View {
        Button { navigate("settings") } label: {
            StateTheme { theme in
                Image(systemName: "gearshape")
                    .font(theme.iconFont(inline: 13))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .background(ThemeCorners(theme.buttonRadius).fill(theme.rowFill(.clear)))
                    .overlay(ThemeCorners(theme.buttonRadius).strokeBorder(theme.panelBorder, lineWidth: theme.hairline))
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("topbar.settings")
        .help("Settings")
    }
}
