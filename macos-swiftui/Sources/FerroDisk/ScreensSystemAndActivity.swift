import AppKit
import FerroDiskAcp
import FerroDiskIdentity
import FerroDiskScanner
import SwiftUI

// MARK: - Screen 06: System -> Processes (Isolated Subviews for Zero Layout Thrash)

struct TelemetryDeckScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var chosen: LiveProcessRow?
    @State private var query: String = ""
    @State private var userOnly: Bool = false

    private static let viewModeOptions: [ThemedMenuOption<Bool>] = [
        ThemedMenuOption(value: false, label: "List"),
        ThemedMenuOption(value: true, label: "By app"),
    ]

    private static let scopeOptions: [ThemedMenuOption<Bool>] = [
        ThemedMenuOption(value: false, label: "All"),
        ThemedMenuOption(value: true, label: "Can quit"),
    ]

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: theme.spaceMd) {
                CpuOscilloscopeCard(model: model)
                MemoryOscilloscopeCard(model: model)
                ActivityWaveformCard(model: model)
            }
            .frame(height: 126)

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(theme.textMuted).allowsHitTesting(false)
                    TextField("Search by name or PID…", text: $query)
                        .textFieldStyle(.plain)
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textPrimary)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.wholeArea)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .clickToType()
                .inputChrome(fill: theme.surface, border: theme.panelBorder)
                .frame(width: 240)

                ThemedSegmentedControl(
                    selection: model.procTreeView,
                    options: Self.viewModeOptions
                ) { wantsTree in
                    if wantsTree != model.procTreeView {
                        model.toggle("proc_tree_view")
                    }
                }

                ThemedSegmentedControl(
                    selection: userOnly,
                    options: Self.scopeOptions
                ) { userOnly = $0 }

                Spacer()
                Text(model.telemetryPaused ? "Paused" : "The \(model.processes.count) busiest")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
                    .help("FerroDisk lists and searches the busiest processes, not all of them.")
                SecondaryActionButton(
                    title: model.telemetryPaused ? "Resume" : "Pause",
                    icon: model.telemetryPaused ? "play.fill" : "pause.fill"
                ) {
                    model.telemetryPaused.toggle()
                }
            }

            ProcessStreamSplitView(
                model: model,
                query: query,
                userOnly: userOnly,
                chosen: $chosen
            )
        }
        .padding(18)
    }
}

private struct CpuCoreTrackShape: Shape {
    let count: Int
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard count > 0, rect.width > 0, rect.height > 0 else { return Path() }
        let spacing: CGFloat = 3
        let barWidth = max(2, (rect.width - spacing * CGFloat(max(0, count - 1))) / CGFloat(count))
        var path = Path()
        for idx in 0..<count {
            let x = rect.minX + CGFloat(idx) * (barWidth + spacing)
            path.addRoundedRect(in: CGRect(x: x, y: rect.minY, width: barWidth, height: rect.height), cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        }
        return path
    }
}

private struct CpuCoreBarsShape: Shape {
    let loads: [Double]
    let hotOnly: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard !loads.isEmpty, rect.width > 0, rect.height > 0 else { return Path() }
        let spacing: CGFloat = 3
        let barWidth = max(2, (rect.width - spacing * CGFloat(max(0, loads.count - 1))) / CGFloat(loads.count))
        var path = Path()
        for (idx, load) in loads.enumerated() {
            let isHot = load > 0.65
            guard isHot == hotOnly else { continue }
            let x = rect.minX + CGFloat(idx) * (barWidth + spacing)
            let barH = max(3, min(rect.height, CGFloat(load) * rect.height))
            let barRect = CGRect(x: x, y: rect.maxY - barH, width: barWidth, height: barH)
            path.addRoundedRect(in: barRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        }
        return path
    }
}

/// One figure with a small chart. All three cards have the same height.
private struct MeterCard<Chart: View>: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    let value: String
    let note: String
    @ViewBuilder let chart: () -> Chart

    var body: some View {
        SurfacePanel(padding: 14) {
            VStack(alignment: .leading, spacing: theme.spaceXs) {
                HStack {
                    Text(title).font(theme.bodyFont(12.5, weight: .medium))
                    Spacer()
                    Text(note).font(theme.bodyFont(12))
                }
                .foregroundStyle(theme.textSecondary).lineLimit(1)
                Text(value).font(theme.numericFont(22, weight: .bold)).foregroundStyle(theme.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                chart()
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct CpuOscilloscopeCard: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    var body: some View {
        MeterCard(title: "CPU", value: String(format: "%.0f%%", model.cpuPercent), note: "\(model.coreLoads.count) cores") {
            ZStack {
                CpuCoreTrackShape(count: model.coreLoads.count, cornerRadius: theme.radius(upTo: 2)).fill(theme.meterTrack)
                CpuCoreBarsShape(loads: model.coreLoads, hotOnly: false, cornerRadius: theme.radius(upTo: 2)).fill(theme.borderStrong)
                CpuCoreBarsShape(loads: model.coreLoads, hotOnly: true, cornerRadius: theme.radius(upTo: 2)).fill(theme.accent)
            }
            .frame(height: 30)
        }
    }
}

private struct MemoryOscilloscopeCard: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    var body: some View {
        let used = model.memTotalGB > 0 ? min(1.0, model.memUsedGB / model.memTotalGB) : 0
        MeterCard(title: "Memory", value: String(format: "%.1f of %.0f GB", model.memUsedGB, model.memTotalGB),
                  note: "\(model.formatMB(model.swapUsedMB)) on disk") {
            GeometryReader { space in
                theme.meterShape.fill(theme.meterTrack).overlay(alignment: .leading) {
                    theme.meterShape.fill(used > 0.85 ? theme.accent : theme.borderStrong).frame(width: space.size.width * used)
                }
            }
            .frame(height: 10)
        }
        .help("When memory is short, macOS moves some of it to the disk.")
    }
}

private struct ActivityWaveformCard: View {
    let model: FerroAppModel

    var body: some View {
        MeterCard(title: "Disk", value: String(format: "%.1f MB/s", model.diskIoMBs), note: "read and written") {
            WaveformVectorView(points: model.ioHistory)
        }
    }
}

private func computeWaveformPoints(_ points: [Double], in rect: CGRect) -> [CGPoint] {
    guard points.count >= 2, rect.width > 0, rect.height > 0 else { return [] }
    let maxV = max(30.0, (points.max() ?? 30.0) * 1.18)
    let stepX = rect.width / CGFloat(max(1, points.count - 1))
    var cgPts: [CGPoint] = []
    cgPts.reserveCapacity(points.count)
    for (i, v) in points.enumerated() {
        let x = rect.minX + CGFloat(i) * stepX
        let norm = min(1.0, max(0.04, v / maxV))
        let y = rect.minY + rect.height * (1.0 - CGFloat(norm))
        cgPts.append(CGPoint(x: x, y: y))
    }
    return cgPts
}

private func buildWaveformLinePath(_ cgPts: [CGPoint]) -> Path {
    var linePath = Path()
    guard !cgPts.isEmpty else { return linePath }
    linePath.move(to: cgPts[0])
    for i in 1..<cgPts.count {
        let prev = cgPts[i - 1]
        let curr = cgPts[i]
        let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
        linePath.addQuadCurve(to: mid, control: prev)
    }
    if let last = cgPts.last { linePath.addLine(to: last) }
    return linePath
}

private struct WaveformLineShape: Shape {
    let points: [Double]

    func path(in rect: CGRect) -> Path {
        buildWaveformLinePath(computeWaveformPoints(points, in: rect))
    }
}

private struct WaveformFillShape: Shape {
    let points: [Double]

    func path(in rect: CGRect) -> Path {
        let cgPts = computeWaveformPoints(points, in: rect)
        guard let first = cgPts.first, let last = cgPts.last else { return Path() }
        var fillPath = buildWaveformLinePath(cgPts)
        fillPath.addLine(to: CGPoint(x: last.x, y: rect.maxY))
        fillPath.addLine(to: CGPoint(x: first.x, y: rect.maxY))
        fillPath.closeSubpath()
        return fillPath
    }
}

private struct WaveformTailDotShape: Shape {
    let points: [Double]

    func path(in rect: CGRect) -> Path {
        let cgPts = computeWaveformPoints(points, in: rect)
        guard let tail = cgPts.last else { return Path() }
        let dotX = min(rect.maxX - 3, tail.x)
        return Path(ellipseIn: CGRect(x: dotX - 3, y: tail.y - 3, width: 6, height: 6))
    }
}

private struct WaveformVectorView: View {
    @Environment(\.uiTheme) private var theme
    let points: [Double]

    var body: some View {
        ZStack {
            WaveformFillShape(points: points)
                .fill(
                    LinearGradient(
                        colors: [theme.chartSeries(0).opacity(0.28), theme.chartSeries(0).opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            WaveformLineShape(points: points)
                .stroke(theme.chartSeries(0), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            WaveformTailDotShape(points: points)
                .fill(theme.chartSeries(0))
        }
        .frame(height: 30)
        .clipped()
    }
}

private enum ProcessSortColumn: String, CaseIterable {
    case name = "Process"
    case pid = "PID"
    case cpu = "CPU"
    case mem = "Memory"
    case io = "Disk"
}

private struct ProcessDisplayEntry: Identifiable, Equatable, Sendable {
    let process: LiveProcessRow
    let depth: Int
    let siblingCount: Int
    let groupKey: String?
    let isCollapsed: Bool
    var id: Int { process.id }
}

private struct ProcessRowView: View, Equatable {
    let entry: ProcessDisplayEntry
    let active: Bool
    let cpuPeak: Double
    let memText: String
    let searchQuery: String
    let theme: UiThemeStyle
    let onSelect: () -> Void
    let onToggleGroup: (() -> Void)?

    nonisolated static func == (lhs: ProcessRowView, rhs: ProcessRowView) -> Bool {
        lhs.entry == rhs.entry
            && lhs.active == rhs.active
            && abs(lhs.cpuPeak - rhs.cpuPeak) < 0.5
            && lhs.memText == rhs.memText
            && lhs.searchQuery == rhs.searchQuery
            && lhs.theme == rhs.theme
    }

    private func highlightedName(_ name: String) -> AttributedString {
        var attr = AttributedString(name)
        guard !searchQuery.isEmpty,
              let range = attr.range(of: searchQuery, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return attr
        }
        attr[range].foregroundColor = theme.accentText
        attr[range].font = theme.bodyFont(12.5, weight: .bold)
        return attr
    }

    var body: some View {
        let p = entry.process
        let cpuFraction = min(1.0, max(0.0, p.cpu / max(1.0, cpuPeak)))

        Button(action: onSelect) {
            HStack(spacing: theme.spaceSm) {
                HStack(spacing: 6) {
                    if entry.depth > 0 {
                        HStack(spacing: 4) {
                            Rectangle()
                                .fill(theme.borderStrong)
                                .frame(width: 1.5, height: 14)
                            Rectangle()
                                .fill(theme.borderStrong)
                                .frame(width: 6, height: 1.5)
                        }
                        .padding(.leading, 8)
                    } else if entry.siblingCount > 0, let toggle = onToggleGroup, let key = entry.groupKey {
                        Button(action: toggle) {
                            Image(systemName: entry.isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted)
                                .frame(width: 14, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.wholeArea)
                        .help(entry.isCollapsed
                            ? "Expand \(entry.siblingCount) grouped processes in \(key)"
                            : "Collapse \(entry.siblingCount) grouped processes in \(key)")
                    }
                    Text(highlightedName(p.name))
                        .font(theme.bodyFont(12.5, weight: entry.depth == 0 ? .medium : .regular))
                        .foregroundStyle(entry.depth == 0 ? theme.textPrimary : theme.textSecondary)
                        .lineLimit(1)
                    if entry.siblingCount > 0 {
                        Text("+\(entry.siblingCount)")
                            .font(theme.monoFont(10))
                            .foregroundStyle(theme.textMuted)
                            .help("\(entry.siblingCount) related helper processes grouped under \(entry.groupKey ?? p.name)")
                    } else if p.isProtected {
                        Text("Protected")
                            .font(theme.monoFont(10))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.isDark ? theme.canvas : theme.elevated))
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(verbatim: String(p.id))
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 56, alignment: .trailing)

                Text(String(format: "%.1f%%", p.cpu))
                    .font(theme.monoFont(11.5, weight: p.cpu >= 25 ? .semibold : .regular))
                    .foregroundStyle(theme.textPrimary)
                    .frame(width: 64, alignment: .trailing)

                Text(memText)
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 78, alignment: .trailing)

                Text(p.ioMBs >= 0.05 ? String(format: "%.1f MB/s", p.ioMBs) : "—")
                    .font(theme.monoFont(11.5))
                    .foregroundStyle(p.ioMBs >= 1.0 ? theme.textPrimary : theme.textMuted)
                    .frame(width: 78, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                ZStack(alignment: .leading) {
                    if active {
                        RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                            .fill(theme.elevated.opacity(0.85))
                    }
                    if cpuFraction > 0.005 {
                        let fillOpacity = active ? (theme.isDark ? 0.22 : 0.16) : (p.cpu >= 40 ? 0.16 : 0.08)
                        ProportionalBarShape(fraction: cpuFraction, minWidth: 4, cornerRadius: theme.radiusSm)
                            .fill(theme.accent.opacity(fillOpacity))
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                    .strokeBorder(active ? theme.accent : Color.clear, lineWidth: theme.isHighContrast ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous))
        }
        .buttonStyle(.wholeArea)
    }
}

private struct ProcessStreamSplitView: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let query: String
    let userOnly: Bool
    @Binding var chosen: LiveProcessRow?
    @State private var toQuit: LiveProcessRow?
    @State private var sortColumn: ProcessSortColumn = .cpu
    @State private var sortAscending: Bool = false
    @State private var collapsedTreeGroups: Set<String> = []

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sortedProcesses: [LiveProcessRow] {
        let q = trimmedQuery.lowercased()
        let base = model.processes.filter { proc in
            if userOnly && proc.isProtected { return false }
            if q.isEmpty { return true }
            return proc.name.lowercased().contains(q) || "\(proc.id)".contains(q)
        }

        if sortColumn == .cpu && !sortAscending { return base }
        return base.sorted { lhs, rhs in
            let ordered: Bool
            switch sortColumn {
            case .name:
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp == .orderedSame { return lhs.id < rhs.id }
                ordered = (cmp == .orderedAscending)
            case .pid:
                ordered = lhs.id < rhs.id
            case .cpu:
                if lhs.cpu == rhs.cpu { return lhs.id < rhs.id }
                ordered = lhs.cpu < rhs.cpu
            case .mem:
                if lhs.memMB == rhs.memMB { return lhs.id < rhs.id }
                ordered = lhs.memMB < rhs.memMB
            case .io:
                if lhs.ioMBs == rhs.ioMBs { return lhs.id < rhs.id }
                ordered = lhs.ioMBs < rhs.ioMBs
            }
            return sortAscending ? ordered : !ordered
        }
    }

    private static func appBundleGroupName(for path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        let prefix = String(path[..<range.lowerBound])
        let leaf = URL(fileURLWithPath: prefix).lastPathComponent
        return leaf.isEmpty ? nil : leaf
    }

    private func displayEntries(from flat: [LiveProcessRow]) -> [ProcessDisplayEntry] {
        guard model.procTreeView else {
            return flat.map { ProcessDisplayEntry(process: $0, depth: 0, siblingCount: 0, groupKey: nil, isCollapsed: false) }
        }

        var grouped: [String: [LiveProcessRow]] = [:]
        var standalone: [LiveProcessRow] = []
        var orderKeys: [String] = []

        for proc in flat {
            if let bundle = Self.appBundleGroupName(for: proc.path) {
                if grouped[bundle] == nil { orderKeys.append(bundle) }
                grouped[bundle, default: []].append(proc)
            } else {
                standalone.append(proc)
            }
        }

        var entries: [ProcessDisplayEntry] = []
        entries.reserveCapacity(flat.count)
        for key in orderKeys {
            guard var members = grouped[key], !members.isEmpty else { continue }
            let isCollapsed = collapsedTreeGroups.contains(key)
            // Place exact bundle-name parent first if present.
            if let parentIdx = members.firstIndex(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame }) {
                let parent = members.remove(at: parentIdx)
                entries.append(ProcessDisplayEntry(process: parent, depth: 0, siblingCount: members.count, groupKey: members.isEmpty ? nil : key, isCollapsed: isCollapsed))
                if !isCollapsed {
                    for child in members {
                        entries.append(ProcessDisplayEntry(process: child, depth: 1, siblingCount: 0, groupKey: key, isCollapsed: false))
                    }
                }
            } else if members.count > 1 {
                let lead = members.removeFirst()
                entries.append(ProcessDisplayEntry(process: lead, depth: 0, siblingCount: members.count, groupKey: key, isCollapsed: isCollapsed))
                if !isCollapsed {
                    for child in members {
                        entries.append(ProcessDisplayEntry(process: child, depth: 1, siblingCount: 0, groupKey: key, isCollapsed: false))
                    }
                }
            } else {
                entries.append(ProcessDisplayEntry(process: members[0], depth: 0, siblingCount: 0, groupKey: nil, isCollapsed: false))
            }
        }
        for proc in standalone {
            entries.append(ProcessDisplayEntry(process: proc, depth: 0, siblingCount: 0, groupKey: nil, isCollapsed: false))
        }
        return entries
    }

    private func toggleTreeGroup(_ key: String) {
        if collapsedTreeGroups.contains(key) {
            collapsedTreeGroups.remove(key)
        } else {
            collapsedTreeGroups.insert(key)
        }
    }

    private func toggleSort(_ column: ProcessSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = (column == .name)
        }
    }

    private func sortHeader(_ column: ProcessSortColumn, alignment: Alignment, width: CGFloat? = nil) -> some View {
        let active = sortColumn == column
        return Button { toggleSort(column) } label: {
            HStack(spacing: 4) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(column.rawValue)
                    .font(theme.bodyFont(12, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                if active {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.textPrimary)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.wholeArea)
    }

    var body: some View {
        let rows = sortedProcesses
        let entries = displayEntries(from: rows)
        let cpuPeak = max(10.0, rows.lazy.map(\.cpu).max() ?? 100.0)
        let selectedProcess = ProcessChoice.current(chosen, in: model.processes)

        HStack(spacing: 14) {
            SurfacePanel(padding: theme.spaceMd) {
                VStack(spacing: 6) {
                    HStack(spacing: theme.spaceSm) {
                        sortHeader(.name, alignment: .leading)
                        sortHeader(.pid, alignment: .trailing, width: 56)
                        sortHeader(.cpu, alignment: .trailing, width: 64)
                        sortHeader(.mem, alignment: .trailing, width: 78)
                        sortHeader(.io, alignment: .trailing, width: 78)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, theme.spaceXs)

                    Divider().overlay(theme.borderRow)

                    ScrollView {
                        LazyVStack(spacing: theme.spaceXs) {
                            let activePid = selectedProcess?.id
                            let q = trimmedQuery
                            ForEach(entries) { entry in
                                ProcessRowView(
                                    entry: entry,
                                    active: entry.process.id == activePid,
                                    cpuPeak: cpuPeak,
                                    memText: model.formatMB(entry.process.memMB),
                                    searchQuery: q,
                                    theme: theme,
                                    onSelect: { chosen = entry.process },
                                    onToggleGroup: entry.groupKey.map { key in
                                        { toggleTreeGroup(key) }
                                    }
                                )
                                .equatable()
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            SurfacePanel {
                if let selectedProcess {
                    detail(selectedProcess, isListed: model.processes.contains { $0.id == selectedProcess.id && $0.started == selectedProcess.started })
                } else {
                    Text(model.processes.isEmpty ? (model.telemetryPaused ? "Paused." : "Looking…") : "Select a process to see where it runs from, or to ask it to quit.")
                        .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 310)
        }
        .confirmationDialog(
            "Ask \(toQuit?.name ?? "it") to quit?",
            isPresented: Binding(get: { toQuit != nil }, set: { if !$0 { toQuit = nil } }), presenting: toQuit
        ) { process in
            Button("Ask it to quit", role: .destructive) { model.askToQuit(process) }
            Button("Cancel", role: .cancel) {}
        } message: { process in
            Text("\(process.path)\nIt can lose work that isn’t saved.")
        }
    }

    private func detail(_ process: LiveProcessRow, isListed: Bool) -> some View {
        let isRunning = isListed || RunningProcess.isRunning(process)
        return VStack(alignment: .leading, spacing: theme.spaceMd) {
            Text(process.name).font(theme.displayFont(16, weight: .bold)).foregroundStyle(theme.textPrimary)
                .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            Text(process.path).font(theme.monoFont(11.5)).foregroundStyle(theme.textSecondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !isListed {
                Text(isRunning ? "It isn’t among the busiest now. These are its last figures." : "It has ended. These are its last figures.")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.textPrimary).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(theme.borderSubtle)
            figure("PID", "\(process.id)")
            figure("CPU", String(format: "%.1f%%", process.cpu))
            figure("Memory", model.formatMB(process.memMB))
            figure("Disk", String(format: "%.1f MB/s", process.ioMBs))
            Spacer(minLength: 0)
            if process.isProtected {
                Text("macOS needs this process, so FerroDisk doesn’t offer to quit it.")
                    .font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            } else if isRunning {
                SecondaryActionButton(title: "Ask it to quit…", icon: "xmark.circle") { toQuit = process }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func figure(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
            Spacer()
            Text(value).font(theme.monoFont(12)).foregroundStyle(theme.textPrimary)
        }
    }
}

// MARK: - Screen 07: System -> Apps (Live App Vault + Real Leftover Dissector)

struct AppVaultScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var selectedAppId: String? = nil
    @State private var query: String = ""

    private static let sortOptions: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: "largest", label: "Largest"),
        ThemedMenuOption(value: "name", label: "Name"),
        ThemedMenuOption(value: "unused90", label: "Unused 90d+"),
    ]

    private func shortFootprintLabel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("bundle") { return "App" }
        if lower.contains("support") { return "Support" }
        if lower.contains("cache") { return "Caches" }
        if lower.contains("container") { return "Containers" }
        if lower.contains("log") { return "Logs" }
        if lower.contains("pref") { return "Prefs" }
        return raw
    }

    var body: some View {
        let snapshot = model.appSnapshot(query: query, selectedID: selectedAppId)
        let apps = snapshot.rows
        let selectedApp = snapshot.selected
        let maxBytes = snapshot.maxBytes

        VStack(spacing: theme.spaceMd) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(theme.textMuted).allowsHitTesting(false)
                    TextField("Search installed apps…", text: $query)
                        .textFieldStyle(.plain)
                        .font(theme.bodyFont(12.5))
                        .foregroundStyle(theme.textPrimary)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .clickToType()
                .inputChrome(fill: theme.surface, border: theme.panelBorder)
                .frame(width: 240)

                ThemedSegmentedControl(selection: model.appSortMode, options: Self.sortOptions) {
                    model.setAppSortMode($0)
                }

                Spacer()

                if model.isScanningApps && !model.installedApps.isEmpty {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(theme.accent)
                            .frame(width: 6, height: 6)
                        if let date = model.screenCachedAt["system_apps"] {
                            Text("Updating · \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                        } else {
                            Text("Calculating footprints…")
                                .font(theme.monoFont(11)).foregroundStyle(theme.textMuted)
                        }
                    }
                } else if !model.installedApps.isEmpty {
                    Text(model.appsScanWasStopped ? "Indexing stopped" : "\(apps.count) apps")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                }

                SecondaryActionButton(
                    title: model.isScanningApps ? "Stop" : "Rescan /Applications",
                    icon: model.isScanningApps ? "stop.fill" : "arrow.clockwise"
                ) {
                    if model.isScanningApps {
                        model.stopAppIndexing()
                    } else {
                        model.scanApps()
                    }
                }
            }

            HStack(spacing: theme.spaceLg) {
                if model.isScanningApps && model.installedApps.isEmpty {
                    SurfacePanel(padding: theme.spaceXl) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Calculating real /Applications + Library footprint sizes in parallel…").font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if apps.isEmpty {
                    SurfacePanel(padding: theme.spaceXl) {
                        VStack(spacing: 10) {
                            Spacer()
                            Text(model.appSortMode == "unused90"
                                ? "No apps unused for 90+ days match your filter."
                                : "No installed apps match \"\(query)\".")
                                .font(theme.bodyFont(13))
                                .foregroundStyle(theme.textSecondary)
                            if model.appSortMode == "unused90" {
                                SecondaryActionButton(title: "Show All Apps") {
                                    model.setAppSortMode("largest")
                                }
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                            ForEach(apps) { app in
                                let active = app.id == selectedApp?.id
                                Button { selectedAppId = app.id } label: {
                                    SurfacePanel(elevated: active, highlighted: active, padding: 14) {
                                        VStack(spacing: 10) {
                                            FileIcon(path: app.path, size: 48)
                                                .frame(width: 48, height: 48)
                                            Text(app.name)
                                                .font(theme.bodyFont(13, weight: .semibold))
                                                .foregroundStyle(theme.textPrimary)
                                                .lineLimit(1)
                                            GeometryReader { geo in
                                                ZStack(alignment: .leading) {
                                                    theme.meterShape.fill(theme.meterTrack)
                                                    theme.meterShape
                                                        .fill(active ? theme.accent : theme.borderStrong)
                                                        .frame(width: max(10, geo.size.width * CGFloat(Double(app.totalBytes) / Double(maxBytes))))
                                                }
                                            }
                                            .frame(height: 5)
                                            Text(app.totalBytes == 0 && model.isScanningApps ? "Sizing…" : model.formatBytes(app.totalBytes))
                                                .font(theme.monoFont(11.5))
                                                .foregroundStyle(theme.textSecondary)
                                        }
                                    }
                                }
                                .buttonStyle(.wholeArea)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                SurfacePanel(elevated: true, padding: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        if let app = selectedApp {
                            HStack(spacing: theme.spaceMd) {
                                FileIcon(path: app.path, size: 48)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name).font(theme.displayFont(17, weight: .bold)).foregroundStyle(theme.textPrimary).lineLimit(1)
                                    Text(app.bundleId).font(theme.monoFont(11)).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.middle)
                                    HStack(spacing: 4) {
                                        Image(systemName: "clock")
                                            .font(.system(size: 9.5))
                                        Text("Last used: \(app.lastUsedLabel)")
                                            .font(theme.bodyFont(11))
                                    }
                                    .foregroundStyle(app.isUnused90Days ? theme.warning : theme.textMuted)
                                }
                                Spacer()
                                Text(app.totalBytes == 0 && model.isScanningApps ? "Sizing…" : model.formatBytes(app.totalBytes))
                                    .font(theme.numericFont(16, weight: .bold))
                                    .foregroundStyle(theme.accent)
                            }

                            Divider().overlay(theme.borderSubtle)

                            // Stacked proportional footprint breakdown bar
                            if !app.footprints.isEmpty && app.totalBytes > 0 {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text("FOOTPRINT BREAKDOWN")
                                        .font(theme.monoFont(10))
                                        .foregroundStyle(theme.textMuted)

                                    GeometryReader { geo in
                                        let totalW = max(1, geo.size.width - 2 * CGFloat(max(0, app.footprints.count - 1)))
                                        let totalB = Double(max(1, app.totalBytes))
                                        HStack(spacing: 2) {
                                            ForEach(Array(app.footprints.enumerated()), id: \.element.id) { idx, fp in
                                                let segW = max(6, totalW * CGFloat(Double(fp.bytes) / totalB))
                                                RoundedRectangle(cornerRadius: theme.radius(upTo: 3), style: .continuous)
                                                    .fill(theme.chartSeries(idx))
                                                    .frame(width: segW)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .clipShape(theme.meterShape)
                                    }
                                    .frame(height: 8)

                                    LazyVGrid(
                                        columns: [GridItem(.adaptive(minimum: 84), spacing: theme.spaceSm)],
                                        alignment: .leading,
                                        spacing: 5
                                    ) {
                                        ForEach(Array(app.footprints.prefix(6).enumerated()), id: \.element.id) { idx, fp in
                                            let pct = Int((Double(fp.bytes) / Double(max(1, app.totalBytes)) * 100.0).rounded())
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(theme.chartSeries(idx))
                                                    .frame(width: 6, height: 6)
                                                Text("\(shortFootprintLabel(fp.label)) \(pct)%")
                                                    .font(theme.monoFont(10))
                                                    .foregroundStyle(theme.textSecondary)
                                                    .lineLimit(1)
                                                    .fixedSize(horizontal: true, vertical: false)
                                            }
                                        }
                                    }
                                }
                            }

                            ScrollView {
                                VStack(spacing: 10) {
                                    ForEach(Array(app.footprints.enumerated()), id: \.element.id) { idx, fp in
                                        HStack(spacing: 10) {
                                            Circle()
                                                .fill(theme.chartSeries(idx))
                                                .frame(width: 8, height: 8)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(fp.label).font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                                                Text(fp.path).font(theme.monoFont(10.5)).foregroundStyle(theme.textMuted).lineLimit(1).truncationMode(.middle)
                                            }
                                            Spacer()
                                            Text(model.formatBytes(fp.bytes)).font(theme.monoFont(11.5)).foregroundStyle(theme.textSecondary)
                                        }
                                    }
                                }
                            }

                            AppRemovalActions(model: model, app: app)
                        } else {
                            Spacer()
                            Text("Select an app to inspect its full footprint.")
                                .font(theme.bodyFont(13))
                                .foregroundStyle(theme.textMuted)
                                .frame(maxWidth: .infinity)
                            Spacer()
                            HStack {
                                SecondaryActionButton(title: "Reveal Bundle", icon: "folder", disabled: true) {}
                                Spacer()
                                PrimaryActionButton(
                                    title: model.isDryRunMode ? "Preview Uninstall" : "Trash App",
                                    icon: model.isDryRunMode ? "eye" : "trash",
                                    disabled: true
                                ) {}
                            }
                        }
                    }
                }
                .frame(width: 370)
            }
        }
        .padding(18)
    }
}

private struct AppRemovalActions: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    let app: InstalledAppRecord
    @State private var verified: AppRemoval?
    @State private var pending: AppRemoval?
    @State private var checked: AppRemovalRequest?

    var body: some View {
        let request = model.appRemovalRequest(for: app)
        let plan = request == checked ? verified : nil
        if plan == nil {
            Text(model.isRemovingApp ? "Moving app files to Trash…"
                 : model.isScanningApps ? "Wait for indexing to finish."
                 : request != checked ? "Checking app files…"
                 : "Reindex to verify the app and its files.")
                .font(theme.bodyFont(11.5))
                .foregroundStyle(theme.textMuted)
        }
        HStack {
            SecondaryActionButton(title: "Reveal Bundle", icon: "folder") {
                NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "/Applications")
            }
            Spacer()
            PrimaryActionButton(
                title: model.isDryRunMode ? "Preview Uninstall" : "Trash App · \(model.formatBytes(app.totalBytes))",
                icon: model.isDryRunMode ? "eye" : "trash", disabled: plan == nil
            ) {
                pending = plan
            }
        }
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
            pending?.request.preview == true ? "Preview uninstall?" : "Move app files to Trash?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { approval in
            Button(approval.request.preview ? "Run Preview" : "Move to Trash",
                   role: approval.request.preview ? nil : .destructive) {
                model.uninstallApp(approval, selected: app)
            }
            Button("Cancel", role: .cancel) {}
        } message: { approval in
            Text(approval.request.paths.joined(separator: "\n"))
        }
    }
}

// MARK: - Screen 11: Settings (5-Tab Native macOS Preferences Sheet — Live Theme Hot-Swap)

private enum PreferencesTab: String, CaseIterable, Identifiable {
    case general
    case scanning
    case safety
    case memory
    case voice
    case appearance
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .scanning: return "Scanning"
        case .safety: return "Safety"
        case .memory: return "Memory"
        case .voice: return "Voice"
        case .appearance: return "Appearance"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .scanning: return "magnifyingglass"
        case .safety: return "lock.shield"
        case .memory: return "brain"
        case .voice: return "waveform"
        case .appearance: return "paintpalette"
        case .about: return "info.circle"
        }
    }
}


struct PreferencesUtilitySheet: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel
    @State private var activeTab: PreferencesTab = .general
    @State private var newExclusionDraft: String = ""


    private static let intervalOptions: [ThemedMenuOption<Int>] = [
        ThemedMenuOption(value: 200, label: "200 ms (5 Hz)"),
        ThemedMenuOption(value: 500, label: "500 ms (2 Hz)"),
        ThemedMenuOption(value: 1000, label: "1 sec"),
        ThemedMenuOption(value: 2000, label: "2 sec"),
        ThemedMenuOption(value: 5000, label: "5 sec"),
    ]

    private static let unitOptions: [ThemedMenuOption<Bool>] = [
        ThemedMenuOption(value: false, label: "Decimal (GB)"),
        ThemedMenuOption(value: true, label: "Binary (GiB)"),
    ]

    private static let duplicateMinOptions: [ThemedMenuOption<Int>] = [
        ThemedMenuOption(value: 200, label: "≥ 200 KB"),
        ThemedMenuOption(value: 1024, label: "≥ 1 MB"),
        ThemedMenuOption(value: 10240, label: "≥ 10 MB"),
        ThemedMenuOption(value: 51200, label: "≥ 50 MB"),
    ]

    private static let concurrencyOptions: [ThemedMenuOption<Int>] = [
        ThemedMenuOption(value: 2, label: "2 workers"),
        ThemedMenuOption(value: 4, label: "4 workers"),
        ThemedMenuOption(value: 6, label: "6 workers"),
        ThemedMenuOption(value: 8, label: "8 workers"),
        ThemedMenuOption(value: 12, label: "12 workers"),
    ]

    private static let deletionModeOptions: [ThemedMenuOption<String>] = [
        ThemedMenuOption(value: "trash", label: "Move to Trash"),
        ThemedMenuOption(value: "dry_run", label: "Dry-Run Only"),
    ]

    private var defaultScopeOptions: [ThemedMenuOption<String>] {
        let home = NSHomeDirectory()
        let downloads = "\(home)/Downloads"
        var opts: [ThemedMenuOption<String>] = [
            ThemedMenuOption(value: home, label: "Home (~)"),
            ThemedMenuOption(value: downloads, label: "Downloads", detail: "~/Downloads"),
            ThemedMenuOption(value: "/", label: "Macintosh HD", detail: "/"),
        ]
        for v in model.mountedVolumes where v.id != home && v.id != downloads && v.id != "/" {
            opts.append(ThemedMenuOption(value: v.id, label: v.name, detail: v.id))
        }
        return opts
    }

    private var normalizedDefaultScopeSelection: String {
        if model.defaultScanScope == "home" { return NSHomeDirectory() }
        return model.defaultScanScope
    }

    private var excludedPathTokens: [String] {
        model.excludedPathsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func addExclusionToken() {
        let trimmed = newExclusionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var tokens = excludedPathTokens
        if !tokens.contains(trimmed) {
            tokens.append(trimmed)
            model.setExcludedPathsText(tokens.joined(separator: ", "))
        }
        newExclusionDraft = ""
    }

    private func removeExclusionToken(_ token: String) {
        let remaining = excludedPathTokens.filter { $0 != token }
        model.setExcludedPathsText(remaining.joined(separator: ", "))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sheet Title & Dismiss Row
            HStack {
                Text("Settings")
                    .font(theme.displayFont(16, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Spacer()
                SecondaryActionButton(title: "Done") { model.showPreferencesSheet = false }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, theme.spaceLg)
            .padding(.bottom, theme.spaceMd)

            // Native 5-Tab Strip
            HStack(spacing: 6) {
                ForEach(PreferencesTab.allCases) { tab in
                    let active = activeTab == tab
                    Button { activeTab = tab } label: {
                        VStack(spacing: theme.spaceXs) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? theme.accent : theme.textSecondary)
                            Text(tab.title)
                                .font(theme.bodyFont(11.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                                .fill(active ? theme.elevated : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                                .strokeBorder(active ? theme.accent.opacity(theme.isHighContrast ? 1.0 : 0.75) : Color.clear, lineWidth: theme.isHighContrast ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(.wholeArea)
                }
            }
            .padding(.horizontal, theme.spaceLg)
            .padding(.bottom, theme.spaceMd)

            Divider().overlay(theme.panelBorder)

            // Active Tab Content (sized cleanly so all 6 tabs fit cleanly)
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                switch activeTab {
                case .general:
                    generalTab
                case .scanning:
                    scanningTab
                case .safety:
                    safetyTab
                case .memory:
                    memoryTab
                case .voice:
                    voiceTab
                case .appearance:
                    appearanceTab
                case .about:
                    aboutTab
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, theme.spaceLg)
        }
        .frame(width: 760, height: 676)
        .background(theme.canvas)
    }

    // MARK: Tab 1 — General

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Telemetry Update Interval")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Controls live CPU, memory, and waveform refresh cadence")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    ThemedMenuPicker(
                        selection: model.updateIntervalMs,
                        options: Self.intervalOptions,
                        width: 148
                    ) { model.setUpdateInterval($0) }
                }
            }

            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Storage Size Units")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Format byte counts in base-10 (GB) or base-2 (GiB)")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    ThemedSegmentedControl(
                        selection: model.useBinaryUnits,
                        options: Self.unitOptions
                    ) { model.setUseBinaryUnits($0) }
                }
            }

            SurfacePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Scan Scope")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("Initial directory used for Large Files, Duplicates, and Sunburst")
                                .font(theme.bodyFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        ThemedMenuPicker(
                            selection: normalizedDefaultScopeSelection,
                            options: defaultScopeOptions,
                            icon: "externaldrive",
                            fallbackLabel: URL(fileURLWithPath: normalizedDefaultScopeSelection).lastPathComponent,
                            width: 172
                        ) { model.setDefaultScanScope($0) }

                        SecondaryActionButton(title: "Choose…", icon: "folder") {
                            model.pickFolder(title: "Choose default scan folder") { path in
                                model.setDefaultScanScope(path)
                            }
                        }
                    }

                    Text("Active path: \(normalizedDefaultScopeSelection)")
                        .font(theme.monoFont(11))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    // MARK: Tab 2 — Scanning

    private var scanningTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SurfacePanel(padding: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: theme.spaceSm) {
                        HStack(spacing: theme.spaceMd) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Real-Time Disk Index")
                                    .font(theme.bodyFont(12.5, weight: .semibold))
                                    .foregroundStyle(theme.textPrimary)
                                Text(model.liveIndexStatusLabel)
                                    .font(theme.monoFont(11))
                                    .foregroundStyle(model.bootIndexStats?.isWatchingLive == true ? theme.accentText : theme.textMuted)
                            }
                            Spacer()
                            SecondaryActionButton(
                                title: "Rebuild Index",
                                icon: "arrow.clockwise",
                                disabled: model.bootIndexStats?.isBuilding == true
                            ) {
                                model.rebuildLiveIndex()
                            }
                        }

                        Divider().overlay(theme.borderRow)
                        BackgroundIndexingRow(
                            registration: model.indexServiceRegistration,
                            state: model.indexServiceStatus?.state,
                            toggle: model.toggleIndexService,
                            togglePause: model.toggleIndexServicePause,
                            openLoginItems: model.openSentinelLoginItemsSettings,
                            openDiskAccess: model.openFullDiskAccessSettings
                        )
                        .task {
                            while !Task.isCancelled {
                                await model.refreshIndexService()
                                try? await Task.sleep(for: .seconds(3))
                            }
                        }

                        let externalVols = model.mountedVolumes.filter { $0.id != "/" && $0.id != NSHomeDirectory() && !$0.id.hasPrefix(NSHomeDirectory() + "/") }
                        if !externalVols.isEmpty {
                            Divider().overlay(theme.borderRow)
                            ForEach(externalVols) { vol in
                                let isEnabled = model.indexedExternalVolumes.contains(vol.id)
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(vol.name)
                                            .font(theme.bodyFont(12, weight: .medium))
                                            .foregroundStyle(theme.textPrimary)
                                        Text(vol.id)
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    ThemedSwitch(
                                        isOn: isEnabled,
                                        accessibilityLabel: "Index \(vol.name) in real time"
                                    ) { model.toggleExternalVolumeIndexing(vol.id) }
                                }
                            }
                        }
                    }
                }

                SurfacePanel(padding: theme.spaceMd) {
                VStack(spacing: 10) {
                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Include Hidden Files in Scans")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("Inspect dotfiles, .cache, .ollama, and hidden build directories")
                                .font(theme.bodyFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        ThemedSwitch(
                            isOn: model.includeHiddenInScans,
                            accessibilityLabel: "Include Hidden Files in Scans"
                        ) { model.setIncludeHidden(!model.includeHiddenInScans) }
                    }

                    Divider().overlay(theme.borderRow)

                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Scan priority")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("Low limits scans to one worker and pauses between batches during repairs.")
                                .font(theme.bodyFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        ThemedMenuPicker(
                            selection: model.scanPriority,
                            options: ScanPriority.allCases.map { ThemedMenuOption(value: $0, label: $0.label) },
                            fallbackLabel: model.scanPriority.label,
                            width: 126
                        ) { model.scanPriority = $0 }
                    }
                }
            }

            SurfacePanel(padding: theme.spaceMd) {
                VStack(spacing: 10) {
                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Duplicate Minimum File Size")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("Skip smaller files during two-phase SHA-256 deduplication")
                                .font(theme.bodyFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        ThemedMenuPicker(
                            selection: model.duplicateMinKB,
                            options: Self.duplicateMinOptions,
                            fallbackLabel: "≥ \(model.duplicateMinKB) KB",
                            width: 126
                        ) { model.setDuplicateMinKB($0) }
                    }

                    Divider().overlay(theme.borderRow)

                    HStack(spacing: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Worker limit")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text("Low uses one worker. Balanced uses up to six. High uses the selected limit.")
                                .font(theme.bodyFont(11))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        ThemedMenuPicker(
                            selection: model.scanConcurrency,
                            options: Self.concurrencyOptions,
                            fallbackLabel: "\(model.scanConcurrency) workers",
                            width: 126,
                            disabled: model.scanPriority == .low
                        ) { model.setScanConcurrency($0) }
                    }
                }
            }

            SurfacePanel(padding: theme.spaceMd) {
                VStack(alignment: .leading, spacing: theme.spaceSm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Excluded Paths")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Paths or directory names skipped during user-scoped scans")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }

                    if !excludedPathTokens.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: theme.spaceSm)], alignment: .leading, spacing: 6) {
                            ForEach(excludedPathTokens, id: \.self) { token in
                                HStack(spacing: 6) {
                                    Text(token)
                                        .font(theme.monoFont(11))
                                        .foregroundStyle(theme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 2)
                                    Button { removeExclusionToken(token) } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(theme.textMuted)
                                    }
                                    .buttonStyle(.wholeArea)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.65)))
                                .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                            }
                        }
                    }

                    HStack(spacing: theme.spaceSm) {
                        TextField("Add path or folder (e.g. .git)", text: $newExclusionDraft)
                            .textFieldStyle(.plain)
                            .font(theme.monoFont(12))
                            .foregroundStyle(theme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .clickToType()
                            .inputChrome(fill: theme.isDark ? theme.canvas : theme.elevated.opacity(0.65), border: theme.panelBorder)
                            .onSubmit { addExclusionToken() }

                        SecondaryActionButton(
                            title: "Add",
                            icon: "plus",
                            disabled: newExclusionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            addExclusionToken()
                        }
                    }
                }
            }
            }
        }
    }

    // MARK: Tab 3 — Safety

    private var safetyTab: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Deletion Mode")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Ferro never permanently deletes files without macOS Trash recovery")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    ThemedSegmentedControl(
                        selection: model.deletionMode,
                        options: Self.deletionModeOptions
                    ) { model.setDeletionMode($0) }
                }
            }

            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Protected System Paths (SIP Guard)")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("/System, /usr, /bin, /sbin, /Applications, and Home root are always locked")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.success)
                        Text("On · Protected")
                            .font(theme.monoFont(11, weight: .medium))
                            .foregroundStyle(theme.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: theme.badgeRadius).fill(theme.isDark ? theme.canvas : theme.elevated))
                    .overlay(RoundedRectangle(cornerRadius: theme.badgeRadius).strokeBorder(theme.panelBorder, lineWidth: 1))
                }
            }

            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI Core Action Mode")
                            .font(theme.bodyFont(12.5, weight: .semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Keep AI Core read-only or allow approval-gated cleanup proposals")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    ThemedSegmentedControl(
                        selection: model.aiMutationsOn,
                        options: [
                            ThemedMenuOption(value: false, label: "Read-only"),
                            ThemedMenuOption(value: true, label: "Propose"),
                        ]
                    ) { wantsPropose in
                        if wantsPropose != model.aiMutationsOn {
                            model.toggle("ai_mutations")
                        }
                    }
                }
            }

            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: theme.spaceSm) {
                            Text("Full Disk Access")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Text(model.isCheckingDiskAccess ? "Checking…" : (model.fullDiskAccessGranted ? "Granted" : "Limited"))
                                .font(theme.monoFont(11, weight: .medium))
                                .foregroundStyle(model.fullDiskAccessGranted ? theme.textSecondary : theme.accentText)
                        }
                        Text(model.fullDiskAccessGranted
                            ? "Full visibility across protected macOS folders and caches"
                            : "Required for complete Mail, Safari, Messages, and ~/Library indexing")
                            .font(theme.bodyFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    SecondaryActionButton(title: "Re-check", icon: "arrow.clockwise", disabled: model.isCheckingDiskAccess) {
                        model.refreshFullDiskAccessStatus()
                    }
                    SecondaryActionButton(title: "System Settings", icon: "arrow.up.right") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    // MARK: Tab 4 — Appearance

    private var appearanceTab: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            if let appearance = model.appearance, appearance.lastError != .engineUnavailable {
                Text("Theme for FerroDisk")
                    .font(theme.bodyFont(13, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: theme.spaceMd)], spacing: 12) {
                    themeChoice(nil, selected: appearance.overrideID == nil)
                    ForEach(DiskAppearance.presets, id: \.id) { preset in
                        themeChoice(preset, selected: appearance.overrideID == preset.id)
                    }
                }
                if appearance.lastError != nil {
                    Text("The shared appearance couldn’t load. FerroDisk is keeping the last working theme.")
                        .font(theme.bodyFont(12))
                        .foregroundStyle(theme.warning)
                }
            } else {
                Text("Themes are unavailable. FerroDisk is using system colors.")
                    .font(theme.bodyFont(12))
                    .foregroundStyle(theme.textSecondary)
            }
            SurfacePanel(padding: 14) {
                VStack(spacing: theme.spaceSm) {
                    aboutRow("Active Theme", theme.name)
                    aboutRow("Color Appearance", theme.isDark ? "Dark" : "Light")
                    aboutRow("Contrast", theme.isHighContrast ? "High contrast" : "Standard")
                    aboutRow("Typography", "\(theme.displayFamily.isEmpty ? "SF Pro" : theme.displayFamily) · \(theme.monoFamily.isEmpty ? "SF Mono" : theme.monoFamily)")
                }
            }
        }
    }

    private func themeChoice(_ preset: UiThemeStyle?, selected: Bool) -> some View {
        let label = preset?.name ?? "Follow shared appearance"
        let frame = RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous)
        return Button { model.switchTheme(preset?.id) } label: {
            VStack(spacing: 7) {
                frame.fill(preset?.canvas ?? theme.surface)
                    .frame(height: 64)
                    .overlay {
                        if let preset {
                            HStack(spacing: theme.spaceSm) {
                                RoundedRectangle(cornerRadius: preset.buttonRadius)
                                    .fill(preset.accent)
                                    .frame(width: 32, height: 16)
                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    Rectangle().fill(preset.textPrimary).frame(width: 44, height: 5)
                                    Rectangle().fill(preset.textMuted).frame(width: 32, height: 4)
                                }
                            }
                            .padding(10)
                            .background(preset.surface, in: RoundedRectangle(cornerRadius: preset.radiusSm))
                        } else {
                            Image(systemName: "link")
                                .font(.system(size: 20))
                                .foregroundStyle(theme.textPrimary)
                        }
                    }
                    .overlay {
                        frame.strokeBorder(selected ? theme.accent : theme.borderStrong, lineWidth: selected ? 2 : 1)
                    }
                Text(label)
                    .font(theme.bodyFont(12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Tab 5 — Voice Profiles (Shared System Voice Catalog)

    private func voiceOptions(for binding: VoiceSurfaceBinding) -> [ThemedMenuOption<VoiceSurfaceBinding>] {
        let defaultLabel: String
        if let def = model.systemDefaultVoiceProfile {
            defaultLabel = "Default · \(model.shortVoiceLabel(for: def))"
        } else {
            defaultLabel = "System Default"
        }
        var options: [ThemedMenuOption<VoiceSurfaceBinding>] = [
            ThemedMenuOption(value: .inheritSystemDefault, label: defaultLabel),
        ]
        for entry in model.voiceProfiles {
            options.append(
                ThemedMenuOption(
                    value: .explicit(providerID: entry.providerId),
                    label: model.shortVoiceLabel(for: entry),
                    detail: entry.spec.tone
                )
            )
        }
        if let missingID = model.unavailableVoiceProviderID(for: binding) {
            options.append(
                ThemedMenuOption(
                    value: .explicit(providerID: missingID),
                    label: "\(missingID) (Unavailable)"
                )
            )
        }
        options.append(ThemedMenuOption(value: .disabled, label: "Off (No Directives)"))
        return options
    }

    private var hasVoiceOverrides: Bool {
        model.voicePreferences != FerroVoiceProfilePreferences()
    }

    private var voiceTab: some View {
        let selectedSurface = model.inspectedVoiceSurface
        let effective = model.effectiveVoiceProfile(for: selectedSurface)
        let preview = model.activeVoicePreview(for: selectedSurface)
        let isFallbackCatalog = model.systemDefaultVoiceProfile?.usedFallback ?? false
        let catalogCount = model.voiceProfiles.count
        let catalogSubtitle: String = {
            if let active = model.systemDefaultVoiceProfile {
                let noun = catalogCount == 1 ? "profile" : "profiles"
                return "Default: \(active.name) · \(catalogCount) \(noun) installed"
            }
            return model.isLoadingVoiceProfiles ? "Loading shared voice profiles…" : "No shared voice profiles installed"
        }()

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                SurfacePanel(padding: 14) {
                    HStack(spacing: theme.spaceMd) {
                        Image(systemName: "waveform")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.soft(.accent)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shared Voice Catalog")
                                .font(theme.displayFont(13.5, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                            Text(catalogSubtitle)
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isFallbackCatalog ? theme.warning : (catalogCount > 0 ? theme.success : theme.textMuted))
                                .frame(width: 7, height: 7)
                            Text(isFallbackCatalog ? "Fallback" : (catalogCount > 0 ? "Active" : "Empty"))
                                .font(theme.monoFont(10.5, weight: .medium))
                                .foregroundStyle(theme.textSecondary)
                        }
                        SecondaryActionButton(
                            title: model.isLoadingVoiceProfiles ? "Refreshing…" : "Refresh",
                            icon: "arrow.clockwise",
                            disabled: model.isLoadingVoiceProfiles
                        ) {
                            model.refreshVoiceProfiles()
                            model.loadVoicePreview(for: model.inspectedVoiceSurface)
                        }
                    }
                }

                SurfacePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: theme.spaceSm) {
                            Text("AI Voice Surfaces")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            if hasVoiceOverrides {
                                SecondaryActionButton(title: "Reset to Default", icon: "arrow.counterclockwise") {
                                    model.resetVoicePreferencesToDefault()
                                }
                            }
                        }

                        ForEach(Array(FerroVoiceSurface.allCases.enumerated()), id: \.element.id) { idx, surface in
                            let isSelected = selectedSurface == surface
                            let binding = model.voicePreferences.binding(for: surface)
                            if idx > 0 {
                                Divider().overlay(theme.borderRow)
                            }
                            HStack(spacing: theme.spaceMd) {
                                Button {
                                    model.inspectedVoiceSurface = surface
                                    model.loadVoicePreview(for: surface)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: surface.symbol)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(isSelected ? theme.accent : theme.textSecondary)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(surface.title)
                                                    .font(theme.bodyFont(12.5, weight: .semibold))
                                                    .foregroundStyle(theme.textPrimary)
                                                Text(surface.defaultChannel.rawValue)
                                                    .font(theme.monoFont(10))
                                                    .foregroundStyle(theme.textMuted)
                                            }
                                            Text(surface.subtitle)
                                                .font(theme.bodyFont(11))
                                                .foregroundStyle(theme.textMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.wholeArea)

                                Spacer(minLength: 8)

                                ThemedMenuPicker(
                                    selection: binding,
                                    options: voiceOptions(for: binding),
                                    fallbackLabel: model.effectiveVoiceProfile(for: surface).map { model.shortVoiceLabel(for: $0) } ?? "Off",
                                    width: 248
                                ) { nextBinding in
                                    model.inspectedVoiceSurface = surface
                                    model.setVoiceBinding(nextBinding, for: surface)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                                    .fill(isSelected ? theme.elevated.opacity(theme.isDark ? 0.7 : 0.9) : Color.clear)
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Live Directive & Transform Preview Inspector
                SurfacePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: theme.spaceSm) {
                            Image(systemName: selectedSurface.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.accent)
                            Text("\(selectedSurface.title) Preview")
                                .font(theme.bodyFont(12.5, weight: .semibold))
                                .foregroundStyle(theme.textPrimary)
                            Spacer()
                            Text(selectedSurface.defaultChannel.rawValue)
                                .font(theme.monoFont(10.5))
                                .foregroundStyle(theme.textMuted)
                        }

                        if model.voicePreferences.binding(for: selectedSurface) == .disabled {
                            Text("Voice directives are turned off for \(selectedSurface.title). Responses use the model's default tone.")
                                .font(theme.bodyFont(12))
                                .foregroundStyle(theme.textMuted)
                        } else if let effective, let loaded = preview {
                            VStack(spacing: 5) {
                                aboutRow("Profile", effective.providerId)
                                aboutRow("Standard", effective.spec.standard)
                                aboutRow(
                                    "Cadence",
                                    "\(effective.spec.pace) · ≤ \(effective.spec.maxSentenceWords) words · grade \(String(format: "%.0f", effective.spec.readingGradeTarget))"
                                )
                                aboutRow("Jargon Policy", effective.spec.jargonPolicy)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.65)))
                            .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))

                            VStack(alignment: .leading, spacing: theme.spaceXs) {
                                Text("Injected System Directive")
                                    .font(theme.monoFont(10.5, weight: .medium))
                                    .foregroundStyle(theme.textSecondary)
                                Text(loaded.directives.systemPrompt)
                                    .font(theme.bodyFont(11.5))
                                    .lineSpacing(2)
                                    .foregroundStyle(theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.65)))
                                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                            }

                            if let sample = loaded.sample {
                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    HStack {
                                        Text("Live Output Example")
                                            .font(theme.monoFont(10.5, weight: .medium))
                                            .foregroundStyle(theme.textSecondary)
                                        Spacer()
                                        Text("\(sample.metrics.wordCountBefore) → \(sample.metrics.wordCountAfter) words")
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                    }
                                    Text(sample.transformedText)
                                        .font(theme.bodyFont(11.5))
                                        .lineSpacing(2)
                                        .foregroundStyle(theme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.65)))
                                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.accent.opacity(theme.isHighContrast ? 0.9 : 0.4), lineWidth: 1))
                                }
                            }

                            if !loaded.directives.doRules.isEmpty {
                                VStack(alignment: .leading, spacing: theme.spaceXs) {
                                    Text("Active Guardrails")
                                        .font(theme.monoFont(10.5, weight: .medium))
                                        .foregroundStyle(theme.textSecondary)
                                    ForEach(Array(loaded.directives.doRules.prefix(3).enumerated()), id: \.offset) { _, rule in
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("•")
                                                .foregroundStyle(theme.accent)
                                            Text(rule)
                                                .font(theme.bodyFont(11.5))
                                                .foregroundStyle(theme.textSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        } else if model.isLoadingVoicePreview || model.isLoadingVoiceProfiles {
                            HStack(spacing: theme.spaceSm) {
                                ProgressView().controlSize(.small)
                                Text("Loading live voice directive preview…")
                                    .font(theme.bodyFont(12))
                                    .foregroundStyle(theme.textMuted)
                            }
                        } else {
                            Text("Select a voice profile above to preview its rendered directive.")
                                .font(theme.bodyFont(12))
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear {
            model.openVoiceSettings()
        }
    }

    // MARK: Tab 6 — Memory (Self-Learning On-Device Profile)

    private var memoryTab: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            SurfacePanel(padding: 14) {
                HStack(spacing: theme.spaceMd) {
                    FerroBundledAssetIcon(
                        resourceName: "ferro-memory-256",
                        fallbackSymbol: "brain",
                        size: 36
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("On-Device Machine Memory")
                            .font(theme.displayFont(14, weight: .bold))
                            .foregroundStyle(theme.textPrimary)
                        Text("Tracks 90-day folder growth, learned Keep preferences, and approved rules locally.")
                            .font(theme.bodyFont(11.5))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    SecondaryActionButton(
                        title: "Reset Learned Profile",
                        icon: "arrow.counterclockwise",
                        disabled: model.machineMemory.observedScanCount == 0
                            && model.machineMemory.preferences.isEmpty
                            && model.machineMemory.learnedRules.isEmpty
                    ) {
                        model.resetMachineMemory()
                    }
                }
            }

            HStack(spacing: 10) {
                memoryStatTile("Observed Scans", "\(model.machineMemory.observedScanCount)")
                memoryStatTile("Discovered Roots", "\(model.machineMemory.discoveredDevRoots.count)")
                memoryStatTile("Growth Hotspots", "\(model.growthHotspots.count)")
                memoryStatTile("Learned Preferences", "\(model.machineMemory.preferences.count)")
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    SurfacePanel(padding: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Growth Hotspots")
                                .font(theme.bodyFont(12, weight: .semibold))
                                .foregroundStyle(theme.textSecondary)
                            if model.growthHotspots.isEmpty {
                                Text("No multi-scan growth spikes recorded yet. Run scans over time to track velocity.")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textMuted)
                            } else {
                                ForEach(model.growthHotspots.prefix(5)) { spot in
                                    HStack(spacing: theme.spaceSm) {
                                        Text(spot.label)
                                            .font(theme.bodyFont(12, weight: .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text("+\(model.formatBytes(spot.deltaBytes))")
                                            .font(theme.monoFont(11, weight: .medium))
                                            .foregroundStyle(theme.warning)
                                        Text("(\(model.formatBytes(spot.bytesPerDay))/d)")
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SurfacePanel(padding: theme.spaceMd) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Learned Preferences")
                                .font(theme.bodyFont(12, weight: .semibold))
                                .foregroundStyle(theme.textSecondary)
                            if model.machineMemory.preferences.isEmpty {
                                Text("Decline a cleanup proposal, toggle off a target, or add an exclusion to teach FERRO what to keep.")
                                    .font(theme.bodyFont(11.5))
                                    .foregroundStyle(theme.textMuted)
                            } else {
                                ForEach(model.machineMemory.preferences.prefix(8)) { entry in
                                    HStack(spacing: theme.spaceSm) {
                                        Text(entry.sentiment.displayLabel)
                                            .font(theme.monoFont(10.5, weight: .medium))
                                            .foregroundStyle(entry.sentiment == .keep ? theme.success : theme.accentText)
                                        Text(entry.label)
                                            .font(theme.bodyFont(12, weight: .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text("\(entry.confirmCount)x")
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                        Button {
                                            model.removeMemoryPreference(entry.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(theme.textMuted)
                                                .padding(4)
                                        }
                                        .buttonStyle(.wholeArea)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !model.machineMemory.learnedRules.isEmpty {
                        SurfacePanel(padding: theme.spaceMd) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Graduated Cleanup Rules")
                                    .font(theme.bodyFont(12, weight: .semibold))
                                    .foregroundStyle(theme.textSecondary)
                                ForEach(model.machineMemory.learnedRules.prefix(6)) { rule in
                                    HStack(spacing: theme.spaceSm) {
                                        Text(rule.label)
                                            .font(theme.bodyFont(12, weight: .medium))
                                            .foregroundStyle(theme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Text(rule.scope)
                                            .font(theme.monoFont(10.5))
                                            .foregroundStyle(theme.textMuted)
                                        Button {
                                            model.removeLearnedRule(rule.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(theme.textMuted)
                                                .padding(4)
                                        }
                                        .buttonStyle(.wholeArea)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func memoryStatTile(_ title: String, _ value: String) -> some View {
        SurfacePanel(padding: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(value)
                    .font(theme.numericFont(18, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text(title)
                    .font(theme.monoFont(10))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Tab 6 — About

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            SurfacePanel(elevated: true, padding: theme.spaceLg) {
                HStack(spacing: 14) {
                    if let img = ferroIconImage() {
                        Image(nsImage: img)
                            .resizable()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(BuildIdentity.name)
                            .font(theme.displayFont(18, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(theme.textPrimary)
                        Text("Native macOS · v\(BuildIdentity.version)")
                            .font(theme.monoFont(11))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Text(model.auditPassed ? "Audit OK" : "Check Audit")
                        .font(theme.monoFont(11, weight: .medium))
                        .foregroundStyle(model.auditPassed ? theme.success : theme.warning)
                        .padding(.horizontal, 9)
                        .padding(.vertical, theme.spaceXs)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                }
            }

            SurfacePanel(padding: 14) {
                VStack(spacing: theme.spaceSm) {
                    aboutRow("Ferro Core Engine", model.bridgeConnected ? "Connected" : "Standby")
                    aboutRow("Primary Volume", "\(model.volume.name) · \(model.formatBytes(model.volume.freeBytes)) free")
                    aboutRow("Mounted Volumes", "\(model.mountedVolumes.count) detected")
                    aboutRow("Verified Operations", "\(model.history.count) logged")
                }
            }

            SurfacePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        FerroBundledAssetIcon(
                            resourceName: "ferro-mcp-256",
                            fallbackSymbol: "cable.connector",
                            size: 32
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Universal MCP Server")
                                .font(theme.displayFont(13.5, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                            Text("\(model.mcpDetectiveToolCount) tools · \(model.mcpPlaybookCount) playbooks across detected harnesses")
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        SecondaryActionButton(
                            title: model.isSyncingMcpHarnesses ? "Syncing…" : "Sync All Harnesses",
                            icon: "arrow.triangle.2.circlepath",
                            disabled: model.isSyncingMcpHarnesses || BuildIdentity.isPreview
                        ) {
                            model.syncUniversalMcpHarnesses(forceInstall: true)
                        }
                    }

                    VStack(spacing: 6) {
                        aboutRow("Installed Binary", BuildIdentity.isPreview ? "Previews leave the normal app’s command alone" : "~/.local/bin/ferrodisk-mcp")
                        if let report = model.mcpSyncReport {
                            aboutRow("Connected Harnesses", "\(report.registeredCount) / \(report.detectedCount) detected")
                        } else {
                            aboutRow("Connected Harnesses", "Checking…")
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSm).fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.65)))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSm).strokeBorder(theme.panelBorder, lineWidth: 1))
                }
            }
        }
    }

    private func aboutRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(theme.bodyFont(12))
                .foregroundStyle(theme.textMuted)
            Spacer()
            Text(value)
                .font(theme.monoFont(11.5))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
