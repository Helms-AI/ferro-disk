import FerroDiskSentinel
import SwiftUI

/// The known things that fill this disk, and what Sentinel may do about the selected one.
struct RecipesView: View {
    @Environment(\.uiTheme) private var theme
    let rows: [RecipePresentation]
    /// Why there are no rows yet.
    let note: String?
    /// False while FerroDisk still reads the disk, so sizes are missing.
    let isIndexComplete: Bool
    let canEdit: Bool
    let allow: (SentinelRecipe) -> Void
    let stop: (SentinelRecipe) -> Void
    let reveal: (String) -> Void

    @State private var selected: String?
    @State private var asking: RecipePresentation?

    private var current: RecipePresentation? { rows.first { $0.id == selected } ?? rows.first }

    var body: some View {
        HStack(alignment: .top, spacing: theme.spaceMd) {
            list.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let current {
                RecipeDetail(row: current, canEdit: canEdit, ask: { asking = current }, stop: stop, reveal: reveal)
                    .frame(width: theme.sidePanelWidth(380))
                    .frame(maxHeight: .infinity)
            }
        }
        .confirmationDialog(
            "Let Sentinel clean \(asking?.recipe.name ?? "this")?",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking
        ) { row in
            Button("Let Sentinel delete this", role: .destructive) { allow(row.recipe) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text("Whenever it is over \(row.limit), Sentinel deletes its contents for good, at most once a day and without asking again. \(row.recipe.note)")
        }
    }

    @ViewBuilder private var list: some View {
        if rows.isEmpty {
            SurfacePanel {
                Text(note ?? "None of the caches that Sentinel knows are on this Mac.")
                    .font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            SurfacePanel(padding: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        group("Over their limit", rows.filter(\.isOverLimit), tone: theme.warning)
                        group("Below their limit", rows.filter { $0.state == .underLimit }, tone: theme.textSecondary)
                        group(isIndexComplete ? "Size unknown" : "Not measured yet", rows.filter { $0.state == .unmeasured }, tone: theme.textSecondary, 
                            detail: isIndexComplete ? nil : "FerroDisk is still reading this disk")
                    }
                    .padding(.bottom, theme.spaceSm)
                }
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ rows: [RecipePresentation], tone: Color, detail: String? = nil) -> some View {
        if !rows.isEmpty {
            HStack {
                Text("\(title)  \(rows.count)").font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(tone)
                Spacer()
                if let detail { Text(detail).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary) }
            }
                .padding(.horizontal, theme.spaceLg).padding(.top, theme.spaceMd).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                StateTheme(isSelected: row.id == current?.id) { _ in
                    RecipeRow(row: row, isSelected: row.id == current?.id) { selected = row.id }
                }
            }
        }
    }
}

private struct RecipeRow: View {
    @Environment(\.uiTheme) private var theme
    let row: RecipePresentation
    let isSelected: Bool
    let select: () -> Void

    private var status: (text: String, color: Color)? {
        switch row.permission {
        case .cleans: ("Cleans itself", theme.success)
        case .waits: ("Allowed, waiting", theme.textSecondary)
        case .changed: ("Needs a new answer", theme.warning)
        case .kept: ("You keep this", theme.textSecondary)
        case .notAllowed, .yours: nil
        }
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: theme.spaceMd) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.recipe.name).font(theme.bodyFont(13.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    Text(row.rowNote).font(theme.bodyFont(12)).foregroundStyle(theme.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: theme.spaceMd)
                if let status {
                    Text(status.text).font(theme.bodyFont(12)).foregroundStyle(status.color).fixedSize()
                }
                Text(row.size).font(theme.numericFont(13, weight: .semibold)).foregroundStyle(theme.textPrimary)
                    .frame(minWidth: 72, alignment: .trailing)
            }
            .padding(.horizontal, theme.spaceLg)
            .frame(height: theme.controlHeight(50))
            .background(theme.rowFill(isSelected ? theme.elevated : .clear))
            .overlay(alignment: .leading) { if isSelected { Rectangle().fill(theme.selectionMark).frame(width: 3) } }
            .overlay(alignment: .bottom) { Rectangle().fill(theme.borderSubtle).frame(height: 1).padding(.horizontal, theme.spaceLg) }
        }
        .buttonStyle(.wholeArea)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct RecipeDetail: View {
    @Environment(\.uiTheme) private var theme
    let row: RecipePresentation
    let canEdit: Bool
    let ask: () -> Void
    let stop: (SentinelRecipe) -> Void
    let reveal: (String) -> Void

    var body: some View {
        SurfacePanel {
            VStack(alignment: .leading, spacing: theme.spaceMd) {
                ScrollView {
                    VStack(alignment: .leading, spacing: theme.spaceLg) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.recipe.name).heading(17).foregroundStyle(theme.textPrimary)
                            Text(row.size.isEmpty ? row.sizeNote : "\(row.size). \(row.sizeNote).")
                                .font(theme.bodyFont(12.5)).foregroundStyle(row.isOverLimit ? theme.warning : theme.textSecondary)
                        }
                        part("If it is deleted") { body(row.recipe.note) }
                        if !row.folders.isEmpty {
                            part(row.folders.count == 1 ? "Folder" : "Folders") { ForEach(row.folders, id: \.self, content: folder) }
                        }
                        if !row.otherFolders.isEmpty {
                            part(row.folders.isEmpty ? "Folders without a known size" : "Also covered, if they appear") {
                                Text(row.otherFolders.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
                                    .font(theme.monoFont(12)).lineSpacing(theme.lineSpacing(3)).foregroundStyle(theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                        }
                        if row.canBeAllowed {
                            part("Sentinel waits while these run") { body(row.recipe.busy.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(theme.borderSubtle).frame(height: 1)
                decision
            }
        }
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(theme.bodyFont(12.5, weight: .semibold)).foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func body(_ text: String) -> some View {
        Text(text).font(theme.bodyFont(13)).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func folder(_ folder: RecipePresentation.Folder) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: theme.spaceSm) {
            Text((folder.path as NSString).abbreviatingWithTildeInPath).font(theme.monoFont(12)).foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
            Text(folder.size).font(theme.numericFont(12)).foregroundStyle(theme.textPrimary).fixedSize()
            Button { reveal(folder.path) } label: {
                Image(systemName: "folder").font(theme.iconFont(inline: 12)).foregroundStyle(theme.textSecondary).frame(width: 24, height: 24)
            }
            .buttonStyle(.wholeArea)
            .accessibilityLabel("Show \((folder.path as NSString).lastPathComponent) in Finder")
            .help("Show in Finder")
        }
    }

    @ViewBuilder private var decision: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            switch row.permission {
            case .yours:
                body("This can hold your own data, so Sentinel never deletes it. It only tells you when it grows.")
            case .kept:
                body("You marked a folder here as Keep, so Sentinel never cleans it.")
            case .notAllowed:
                body("Sentinel only tells you about this. You can let it clean by itself.")
                PrimaryActionButton(title: "Let Sentinel clean this…", disabled: !canEdit, action: ask)
            case .changed(let folders):
                body("This changed since you allowed it, so Sentinel stopped cleaning it. "
                    + (folders.isEmpty ? "It now cleans in another way." : "\(folders.count == 1 ? "One folder is" : "\(folders.count) folders are") new."))
                HStack(spacing: theme.spaceSm) {
                    PrimaryActionButton(title: "Allow it again…", disabled: !canEdit, action: ask)
                    SecondaryActionButton(title: "Stop", disabled: !canEdit) { stop(row.recipe) }
                }
            case .waits(let reason):
                body("You allowed this, but nothing is deleted yet. \(reason)")
                SecondaryActionButton(title: "Don’t clean this", disabled: !canEdit) { stop(row.recipe) }
            case .cleans:
                body("Sentinel empties this when it is over \(row.limit), at most once a day. Deleted files don’t go to the Trash.")
                SecondaryActionButton(title: "Stop cleaning this", disabled: !canEdit) { stop(row.recipe) }
            }
        }
    }
}
