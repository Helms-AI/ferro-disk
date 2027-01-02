import SwiftUI

extension HealthDiagnosticTile {
    /// macOS gave no answer, which says nothing about the Mac.
    var isUnknown: Bool { ["Timed out", "Unavailable", "Not reported"].contains(value) }
}

struct HealthSummary {
    let fine: Int
    let attention: Int
    let unknown: Int

    init(_ tiles: [HealthDiagnosticTile]) {
        unknown = tiles.filter(\.isUnknown).count
        fine = tiles.filter { $0.isOptimal && !$0.isUnknown }.count
        attention = tiles.count - fine - unknown
    }

    var score: Int { fine * 100 / max(1, fine + attention) }

    var sentence: String {
        if attention > 0 { return "\(attention) of \(fine + attention + unknown) \(attention == 1 ? "needs" : "need") a look" }
        if unknown > 0 { return "\(fine) \(fine == 1 ? "is" : "are") fine, \(unknown) couldn’t be checked" }
        return "Everything checked is fine"
    }
}

struct HealthMatrixScreen: View {
    @Environment(\.uiTheme) private var theme
    let model: FerroAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spaceMd) {
            HStack(spacing: theme.spaceSm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isCheckingHealth || model.healthTiles.isEmpty ? "Checking this Mac…" : HealthSummary(model.healthTiles).sentence)
                        .font(theme.displayFont(16, weight: .bold)).foregroundStyle(theme.textPrimary)
                    Text("FerroDisk asks macOS. Checking changes nothing.").font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
                }
                Spacer(minLength: theme.spaceMd)
                SecondaryActionButton(title: "Clear DNS cache", icon: "network") { model.clearDnsCache() }
                    .help("Helps when a website moved and this Mac still looks for it in the old place.")
                SecondaryActionButton(title: model.isCheckingHealth ? "Checking…" : "Check again", icon: "arrow.clockwise", disabled: model.isCheckingHealth) {
                    model.runHealthCheck()
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: theme.spaceMd)], spacing: theme.spaceMd) {
                    ForEach(model.healthTiles) { tile in
                        HealthCard(tile: tile, act: tile.actionLabel == nil ? nil : { model.applyHealthAction(for: tile) })
                    }
                }
            }
        }
        .padding(18)
    }
}

private struct HealthCard: View {
    @Environment(\.uiTheme) private var theme
    let tile: HealthDiagnosticTile
    let act: (() -> Void)?

    var body: some View {
        SurfacePanel {
            VStack(alignment: .leading, spacing: theme.spaceSm) {
                HStack(spacing: theme.spaceSm) {
                    Image(systemName: tile.icon).foregroundStyle(theme.textSecondary)
                    Text(tile.title).font(theme.bodyFont(13, weight: .medium)).foregroundStyle(theme.textSecondary)
                    Spacer()
                    if !tile.isOptimal, !tile.isUnknown {
                        Label("Needs a look", systemImage: "exclamationmark.triangle")
                            .font(theme.bodyFont(12, weight: .medium)).foregroundStyle(theme.warning)
                    }
                }
                Text(tile.value).font(theme.displayFont(20, weight: .bold)).foregroundStyle(theme.textPrimary)
                Text(tile.detail).font(theme.bodyFont(12.5)).foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let act, let label = tile.actionLabel { SecondaryActionButton(title: label, action: act) }
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
    }
}
