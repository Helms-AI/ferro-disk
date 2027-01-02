import AppKit
import Combine
import SwiftUI

/// Installed apps with everything that belongs to them, and one place to remove the chosen app.
struct AppVaultScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var selectedAppId: String?
    @State private var query = ""

    private static let sortOptions: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: "largest", label: "Largest"),
        ThemedMenuOption(value: "name", label: "Name"),
        ThemedMenuOption(value: "unused90", label: "Not used for 90 days"),
    ]

    private func size(_ app: InstalledAppRecord) -> String {
        app.totalBytes == 0 && model.isScanningApps ? "Measuring…" : model.formatBytes(app.totalBytes)
    }

    private func headline(_ apps: [InstalledAppRecord]) -> String {
        if model.installedApps.isEmpty { return model.isScanningApps ? "Measuring your apps…" : "No apps measured yet" }
        let text = AppsHeadline(apps: apps, sort: model.appSortMode, size: model.formatBytes(apps.reduce(0) { $0 + $1.totalBytes })).text
        if model.isScanningApps { return "\(text) so far" }
        return model.appsScanWasStopped ? "\(text). Stopped before the end." : text
    }

    var body: some View {
        let snapshot = model.appSnapshot(query: query, selectedID: selectedAppId)
        VStack(spacing: theme.spaceMd) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(theme.iconFont(11)).foregroundStyle(theme.textMuted).allowsHitTesting(false)
                    TextField("Search apps…", text: $query)
                        .textFieldStyle(.plain)
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textPrimary)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .clickToType()
                .inputChrome(.search, fill: theme.surface, border: theme.panelBorder)
                .frame(width: 220)
                ThemedSegmentedControl(selection: model.appSortMode, options: Self.sortOptions) { model.setAppSortMode($0) }
                Spacer(minLength: theme.spaceMd)
                Text(headline(snapshot.rows)).font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary).lineLimit(1)
                SecondaryActionButton(
                    title: model.isScanningApps ? "Stop" : "Measure again",
                    icon: model.isScanningApps ? "stop.fill" : "arrow.clockwise"
                ) { model.isScanningApps ? model.stopAppIndexing() : model.scanApps() }
            }
            HStack(spacing: theme.spaceLg) {
                SurfacePanel(padding: 0) {
                    if snapshot.rows.isEmpty {
                        empty.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(snapshot.rows) { app in
                                    StateTheme(isSelected: app.id == selectedAppId) { _ in
                                        AppRow(app: app, size: size(app), share: Double(app.totalBytes) / Double(snapshot.maxBytes), isSelected: app.id == selectedAppId) {
                                            selectedAppId = app.id
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                SurfacePanel(elevated: true, padding: 18) {
                    if let app = snapshot.selected {
                        AppDetail(model: model, app: app, size: size(app)).id(app.id)
                    } else {
                        Text("Choose an app to see its files and remove it.")
                            .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: theme.sidePanelWidth(370))
            }
        }
        .padding(18)
    }

    @ViewBuilder private var empty: some View {
        if model.installedApps.isEmpty {
            if model.isScanningApps { ProgressView().controlSize(.small) } else { Text("Select Measure again to list your apps.").font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary) }
        } else if query.isEmpty {
            Text("You used every app in the last 90 days, or macOS has no record of its last use.")
                .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary).padding(theme.spaceXl)
        } else {
            Text("No app matches “\(query)”.").font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
        }
    }
}

private struct AppRow: View {
    @Environment(\.uiTheme) private var theme
    let app: InstalledAppRecord
    let size: String
    let share: Double
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: theme.spaceMd) {
                FileIcon(path: app.path, size: 32).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(theme.bodyFont(13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Text(app.lastUsedSentence).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: theme.spaceMd)
                ZStack(alignment: .leading) {
                    theme.meterShape.fill(theme.meterTrack)
                    theme.meterShape.fill(isSelected ? theme.accent : theme.borderStrong).frame(width: max(3, 96 * min(1, share)))
                }
                .frame(width: 96, height: 5)
                .accessibilityHidden(true)
                Text(size).font(theme.monoFont(12)).foregroundStyle(theme.textPrimary).frame(width: theme.textWidth(84), alignment: .trailing)
            }
            .padding(.horizontal, theme.spaceLg)
            .frame(height: theme.controlHeight(52))
        }
        .buttonStyle(.wholeArea)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .background(theme.rowFill(isSelected ? theme.elevated : .clear))
        .overlay(alignment: .leading) { if isSelected { Rectangle().fill(theme.selectionMark).frame(width: 3) } }
        .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1).padding(.horizontal, theme.spaceLg) }
    }
}

private struct AppDetail: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let app: InstalledAppRecord
    let size: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: theme.spaceMd) {
                FileIcon(path: app.path, size: 48).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name).heading(17).foregroundStyle(theme.textPrimary).lineLimit(2)
                    Text(app.bundleId).font(theme.monoFont(11)).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.middle)
                }
            }
            Text("\(size) in \(app.footprints.count == 1 ? "1 place" : "\(app.footprints.count) places"). \(app.lastUsedSentence)")
                .font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(app.footprints) { part in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(part.label).font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                                Spacer()
                                Text(model.formatBytes(part.bytes)).font(theme.monoFont(11.5)).foregroundStyle(theme.textPrimary)
                            }
                            Text(compactDisplayPath(part.path)).font(theme.monoFont(11)).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.vertical, 9)
                        .overlay(alignment: .top) { Rectangle().fill(theme.borderSubtle).frame(height: 1) }
                    }
                }
            }
            AppRemovalActions(model: model, app: app)
        }
    }
}

private struct AppRemovalActions: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let app: InstalledAppRecord
    @State private var verified: AppRemoval?
    @State private var pending: AppRemoval?
    @State private var checked: AppRemovalRequest?
    @State private var running: [URL] = []

    private static var openApps: [URL] { NSWorkspace.shared.runningApplications.compactMap(\.bundleURL) }
    private static var openAppsChanged: Publishers.Merge<NotificationCenter.Publisher, NotificationCenter.Publisher> {
        let center = NSWorkspace.shared.notificationCenter
        return center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
    }

    var body: some View {
        let request = model.appRemovalRequest(for: app)
        let plan = request == checked ? verified : nil
        let isRunning = app.isRunning(among: running)
        if isRunning {
            Text("\(app.name) is open. Quit it first.").font(theme.bodyFont(12)).foregroundStyle(theme.warning)
        } else if plan == nil {
            Text(model.isRemovingApp ? "Moving the app to the Trash…"
                 : model.isScanningApps ? "Wait until every app is measured."
                 : request != checked ? "Checking the app’s files…"
                 : "Measure again to check the app and its files.")
                .font(theme.bodyFont(11.5))
                .foregroundStyle(theme.textMuted)
        }
        HStack {
            SecondaryActionButton(title: "Show in Finder", icon: "folder") {
                NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "/Applications")
            }
            Spacer()
            PrimaryActionButton(
                title: model.isDryRunMode ? "Preview uninstall" : "Move to Trash",
                icon: model.isDryRunMode ? "eye" : "trash", disabled: plan == nil || isRunning
            ) {
                pending = plan
            }
        }
        .onAppear { running = Self.openApps }
        .onReceive(Self.openAppsChanged) { _ in running = Self.openApps }
        .task(id: request) {
            verified = nil
            pending = nil
            checked = nil
            guard let request else { return }
            let result = await request.prepare()
            guard !Task.isCancelled else { return }
            checked = request
            verified = result
        }
        .confirmationDialog(
            pending?.request.preview == true ? "Preview uninstall?" : "Move \(pending?.request.app.name ?? "this app") and its files to the Trash?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { approval in
            Button(approval.request.preview ? "Preview" : "Move to Trash",
                   role: approval.request.preview ? nil : .destructive) {
                model.uninstallApp(approval, selected: app)
            }
            Button("Cancel", role: .cancel) {}
        } message: { approval in
            Text(approval.request.paths.joined(separator: "\n"))
        }
    }
}
