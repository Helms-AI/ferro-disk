import AppKit
import SwiftUI

/// What an entry means. The stored words are older than this screen, and agents read them too.
extension OperationRecord {
    enum Outcome { case dryRun, told, nothing, trashed, cleaned }

    var outcome: Outcome {
        switch status {
        case "Dry Run": .dryRun
        case "Observed": .told
        case "No Changes", "Failed": .nothing
        default: scope == "sentinel" ? .cleaned : .trashed
        }
    }

    static func trashed(
        id: String, title: String, scope: String, items: Int, bytes: Int64, freeBefore: Int64, freeAfter: Int64
    ) -> OperationRecord {
        OperationRecord(
            id: id, timestamp: Date(), title: title, scope: scope, reclaimedBytes: bytes, itemCount: items,
            freeBeforeBytes: freeBefore, freeAfterBytes: freeAfter, status: items > 0 ? "Verified" : "No Changes")
    }

    /// The bytes that really left their place.
    var cleanedBytes: Int64 { outcome == .trashed || outcome == .cleaned ? max(0, reclaimedBytes) : 0 }

    static func cleanedBytes(_ records: [OperationRecord]) -> Int64 { records.reduce(0) { $0 + $1.cleanedBytes } }

    private var items: String { "\(itemCount.formatted()) item\(itemCount == 1 ? "" : "s")" }

    var plainTitle: String {
        if title.hasPrefix("Sentinel Dry-Run") { return "Sentinel tried its jobs" }
        if title.hasPrefix("Sentinel Observe") { return "Sentinel told you about \(items)" }
        if title.hasPrefix("Sentinel Guarded Reclaim") { return "Sentinel cleaned up \(items)" }
        return title.replacingOccurrences(of: "MCP Cleanup · ", with: "")
    }

    var author: String {
        scope == "sentinel" ? "Sentinel" : title.hasPrefix("MCP Cleanup") ? "An agent" : "FerroDisk"
    }

    var label: String {
        switch outcome {
        case .dryRun: "Dry run"
        case .told: "Told you"
        case .nothing: "Nothing moved"
        case .trashed: "Moved to the Trash"
        case .cleaned: "Cleaned up"
        }
    }

    var sentence: String {
        switch outcome {
        case .dryRun: "A dry run. Nothing was moved. It would move \(items) to the Trash."
        case .told: "Sentinel only told you. No file was changed."
        case .nothing: "No file was moved."
        case .trashed:
            "\(items) went to the Trash. You get the space when you empty the Trash."
                + (status == "Partial" ? " Some items couldn’t be moved." : "")
        case .cleaned: "Sentinel cleaned up \(items). Files it moved are in the Trash; what a tool’s own cleaner deleted is gone."
        }
    }
}

struct AuditTimelineScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var selected: String?

    var body: some View {
        let current = model.history.first { $0.id == selected } ?? model.history.first
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            if let current {
                header
                HStack(alignment: .top, spacing: theme.spaceMd) {
                    list(current).frame(maxWidth: .infinity, maxHeight: .infinity)
                    detail(current).frame(width: theme.sidePanelWidth(360)).frame(maxHeight: .infinity)
                }
            } else {
                SurfacePanel {
                    VStack(spacing: theme.spaceMd) {
                        Text("Nothing cleaned yet").heading(16).foregroundStyle(theme.textPrimary)
                        Text("Every cleanup and every dry run is listed here, with what it moved.")
                            .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                        SecondaryActionButton(title: "Open Deep Cleanup", icon: "sparkles") { model.navigate("storage_cleanup") }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(18)
    }

    private var header: some View {
        HStack(spacing: theme.spaceMd) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.formatBytes(OperationRecord.cleanedBytes(model.history))) cleaned up")
                    .heading(16).foregroundStyle(theme.textPrimary)
                Text("Dry runs don’t count.").font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: theme.spaceMd)
            days
            SecondaryActionButton(title: "Copy as JSON", icon: "doc.on.doc") { model.copyHistory() }
            SecondaryActionButton(title: "Export…", icon: "square.and.arrow.up") { model.exportHistoryToFile() }
        }
    }

    private var days: some View {
        let totals = model.historyDailyTotals
        let peak = Double(max(1, totals.max() ?? 1))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(totals.enumerated()), id: \.offset) { index, bytes in
                    let day = Calendar.current.date(byAdding: .day, value: index - totals.count + 1, to: Date()) ?? Date()
                    ThemeCorners(theme.radius(upTo: 1.5))
                        .fill(bytes > 0 ? theme.chartSeries(0) : theme.chartAxis.opacity(0.45))
                        .frame(width: 5, height: bytes > 0 ? max(5, 24 * Double(bytes) / peak) : 3)
                        .help("\(day.formatted(date: .abbreviated, time: .omitted)): \(model.formatBytes(bytes))")
                }
            }
            .frame(height: 24, alignment: .bottom)
            Text("Last 30 days").font(theme.bodyFont(11.5)).foregroundStyle(theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cleaned up in the last 30 days: \(model.formatBytes(totals.reduce(0, +)))")
    }

    private func list(_ current: OperationRecord) -> some View {
        let groups = Dictionary(grouping: model.history) { Calendar.current.startOfDay(for: $0.timestamp) }.sorted { $0.key > $1.key }
        return SurfacePanel(padding: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.key) { day, records in
                        Text(Self.name(of: day)).font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, theme.spaceLg).padding(.top, theme.spaceMd).padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(records) { row($0, isSelected: $0.id == current.id) }
                    }
                }
                .padding(.bottom, theme.spaceSm)
            }
        }
    }

    private static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .long, time: .omitted)
    }

    private func row(_ record: OperationRecord, isSelected: Bool) -> some View {
        Button { selected = record.id } label: {
            StateTheme(isSelected: isSelected) { theme in
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.plainTitle).font(theme.bodyFont(13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                            .lineLimit(1).truncationMode(.middle)
                        Text("\(record.timestamp.formatted(date: .omitted, time: .shortened)), \(record.label.prefix(1).lowercased() + record.label.dropFirst())")
                            .font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                    }
                    Spacer(minLength: theme.spaceMd)
                    if record.reclaimedBytes > 0 {
                        Text(model.formatBytes(record.reclaimedBytes)).font(theme.monoFont(12.5, weight: .medium))
                            .foregroundStyle(record.cleanedBytes > 0 ? theme.textPrimary : theme.textSecondary).fixedSize()
                    }
                }
                .padding(.horizontal, theme.spaceLg).padding(.vertical, 9)
                .background(theme.rowFill(isSelected ? theme.elevated : .clear))
                .overlay(alignment: .leading) { Rectangle().fill(isSelected ? theme.selectionMark : .clear).frame(width: 3) }
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func detail(_ record: OperationRecord) -> some View {
        SurfacePanel {
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                Text(record.plainTitle).heading(16).foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(record.sentence).font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().overlay(theme.borderSubtle)
                line(record.outcome == .dryRun ? "Would move" : "Size", model.formatBytes(record.reclaimedBytes))
                line("Free space before", model.formatBytes(record.freeBeforeBytes))
                line("Free space after", model.formatBytes(record.freeAfterBytes))
                line("Done by", record.author)
                line("When", record.timestamp.formatted(date: .abbreviated, time: .shortened))
                Spacer(minLength: 0)
                Text(record.id).font(theme.monoFont(11)).foregroundStyle(theme.textSecondary).textSelection(.enabled)
                    .help("The number of this entry. Agents can look it up.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
            Spacer(minLength: theme.spaceSm)
            Text(value).font(theme.bodyFont(12.5, weight: .medium)).foregroundStyle(theme.textPrimary).multilineTextAlignment(.trailing)
        }
    }
}
