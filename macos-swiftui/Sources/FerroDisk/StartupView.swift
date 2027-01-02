import ServiceManagement
import SwiftUI

/// When macOS starts an item.
enum StartupMoment: String, Codable, Sendable {
    case login, always, schedule, needed

    var label: String {
        switch self {
        case .login: "At login"
        case .always: "Always on"
        case .schedule: "On a schedule"
        case .needed: "When needed"
        }
    }

    func sentence(forWholeMac: Bool) -> String {
        let start = forWholeMac ? "when the Mac starts" : "when you log in"
        return switch self {
        case .login: "It starts \(start)."
        case .always: "macOS keeps it running, and starts it again if it stops."
        case .schedule: "macOS starts it at set times."
        case .needed: "It waits until a program asks for it."
        }
    }
}

/// Startup items that are in the same state.
struct StartupGroup: Identifiable {
    let title: String
    let items: [StartupAgentCard]
    var id: String { title }

    /// Leftovers come first. Without an answer from macOS, nothing is called running or stopped.
    static func make(_ all: [StartupAgentCard], stateIsKnown: Bool, matching search: String) -> [StartupGroup] {
        let found = search.isEmpty ? all : all.filter { item in
            [item.title, item.name, item.program].contains { $0.localizedCaseInsensitiveContains(search) }
        }
        return Dictionary(grouping: found) { item -> Int in
            if item.programIsGone { return 0 }
            if !item.enabled { return 4 }
            guard stateIsKnown else { return 3 }
            return item.isRunning ? 1 : 2
        }
        .sorted { $0.key < $1.key }
        .map { key, items in
            StartupGroup(
                title: ["Program is gone", "Running now", "Not running", "On", "Turned off"][key],
                items: items.sorted { ($0.title.lowercased(), $0.name) < ($1.title.lowercased(), $1.name) })
        }
    }
}

/// What starts by itself on this Mac, and what one of these items is.
struct StartupScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var search = ""
    @State private var selected: String?

    var body: some View {
        let groups = StartupGroup.make(model.launchAgents, stateIsKnown: model.startupStateIsKnown, matching: search)
        let current = groups.flatMap(\.items).first { $0.id == selected } ?? groups.first?.items.first
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            header
            if !model.startupStateIsKnown, !model.isScanningStartup, !model.launchAgents.isEmpty {
                Text("macOS didn’t say which of these are running. Select Check again to ask once more.")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
            }
            if groups.isEmpty {
                SurfacePanel {
                    Text(model.isScanningStartup ? "Looking…" : search.isEmpty ? "No program has added itself here." : "Nothing matches “\(search)”.")
                        .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(alignment: .top, spacing: theme.spaceMd) {
                    list(groups, current: current).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let current {
                        StartupDetail(item: current, stateIsKnown: model.startupStateIsKnown) { model.revealStartupItem(current) }
                            .frame(width: theme.sidePanelWidth(380)).frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(18)
    }

    private var header: some View {
        HStack(spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What starts by itself").heading(16).foregroundStyle(theme.textPrimary)
                Text("Programs that macOS starts in the background. Apps that open at login are in Login Items.")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: theme.spaceMd)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(theme.iconFont(inline: 11)).foregroundStyle(theme.textSecondary).allowsHitTesting(false)
                TextField("Search…", text: $search).textFieldStyle(.plain).font(theme.bodyFont(12.5)).foregroundStyle(theme.textPrimary)
                    .accessibilityLabel("Search startup items")
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(width: 190).clickToType().inputChrome(.search)
            SecondaryActionButton(title: model.isScanningStartup ? "Checking…" : "Check again", icon: "arrow.clockwise", disabled: model.isScanningStartup) {
                model.scanStartup()
            }
            SecondaryActionButton(title: "Open Login Items", icon: "gearshape") { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    private func list(_ groups: [StartupGroup], current: StartupAgentCard?) -> some View {
        SurfacePanel(padding: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        Text("\(group.title)  \(group.items.count)")
                            .font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, theme.spaceLg).padding(.top, theme.spaceMd).padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.items) { item in
                            StateTheme(isSelected: item.id == current?.id) { _ in
                                StartupRow(item: item, isSelected: item.id == current?.id) { selected = item.id }
                            }
                        }
                    }
                }
                .padding(.bottom, theme.spaceSm)
            }
        }
    }
}

private struct StartupRow: View {
    @Environment(\.uiTheme) private var theme
    let item: StartupAgentCard
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: theme.spaceMd) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(theme.bodyFont(13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    if item.title != item.name { Text(item.name).font(theme.monoFont(11.5)).foregroundStyle(theme.textSecondary) }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: theme.spaceMd)
                Text(item.moment.label).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary).fixedSize()
            }
            .padding(.horizontal, theme.spaceLg).padding(.vertical, 9)
            .background(theme.rowFill(isSelected ? theme.elevated : .clear))
            .overlay(alignment: .leading) { Rectangle().fill(isSelected ? theme.selectionMark : .clear).frame(width: 3) }
        }
        .buttonStyle(.wholeArea)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct StartupDetail: View {
    @Environment(\.uiTheme) private var theme
    let item: StartupAgentCard
    let stateIsKnown: Bool
    let reveal: () -> Void

    var body: some View {
        SurfacePanel {
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                ScrollView {
                    VStack(alignment: .leading, spacing: theme.spaceLg) {
                        Text(item.title).heading(17).foregroundStyle(theme.textPrimary)
                        if item.programIsGone {
                            section("Left behind", "Its program isn’t on this Mac any more, so it can’t start. This often happens after an app is removed. You can move its file to the Trash in Finder.")
                        }
                        section("Now", item.now(stateIsKnown: stateIsKnown))
                        section("When it starts", item.moment.sentence(forWholeMac: item.isProtected))
                        section("For whom", item.audience)
                        if !item.program.isEmpty { section("Program", item.program, isPath: true) }
                        section("File", (item.id as NSString).abbreviatingWithTildeInPath, isPath: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(theme.panelBorder).frame(height: 1)
                SecondaryActionButton(title: "Show file in Finder", icon: "folder", action: reveal)
            }
        }
    }

    private func section(_ title: String, _ text: String, isPath: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(theme.bodyFont(13, weight: .semibold)).foregroundStyle(theme.textPrimary)
            Text(text).font(isPath ? theme.monoFont(12) : theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }
}

extension StartupAgentCard {
    func now(stateIsKnown: Bool) -> String {
        if !enabled { return "Turned off." }
        guard stateIsKnown else { return "On. macOS didn’t say whether it is running." }
        return pid.map { "Running, as process \($0)." } ?? "Not running."
    }

    var audience: String {
        switch stage {
        case "agent": "Only for you."
        case "login": "For everyone who logs in to this Mac."
        default: "For the whole Mac, with full rights. Changing it needs an administrator."
        }
    }
}
