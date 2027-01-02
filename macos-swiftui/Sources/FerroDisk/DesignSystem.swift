import AppKit
import CoreText
import FerroUIThemeKit
import SwiftUI

// MARK: - Font Registration (Bundled OFL Fonts)

enum ThemeFonts {
    private static let registration: Void = {
        for name in ["Syne-Bold", "IBMPlexMono-Regular"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    static func registerBundledFonts() { registration }

    static func isInstalled(_ family: String) -> Bool {
        registerBundledFonts()
        return NSFont(name: family, size: 14) != nil
    }
}

/// What a status means. The theme gives each one a mark color and a soft fill.
enum StatusTone: Sendable {
    case neutral, accent, success, warning, danger
}

// MARK: - SwiftUI presentation of resolved Ferro themes

struct UiThemeStyle: Sendable, Equatable {
    static let system = UiThemeStyle()

    let id: String
    let name: String
    let colorScheme: ColorScheme?
    var isDark: Bool { colorScheme == .dark }
    let reducedMotion: Bool
    let spaceXs: CGFloat
    let spaceSm: CGFloat
    let spaceMd: CGFloat
    let spaceLg: CGFloat
    let spaceXl: CGFloat
    let canvas: Color
    let rail: Color
    let surface: Color
    let elevated: Color
    let borderRow: Color
    let borderSubtle: Color
    let borderStrong: Color
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    /// For icons, fills, borders and large numbers. Small words and links use `accentText`.
    let accent: Color
    let accentText: Color
    let accentFg: Color
    let accentSoft: Color
    let success: Color
    let successSoft: Color
    let warning: Color
    let warningSoft: Color
    let danger: Color
    let dangerSoft: Color
    let reason: Color
    let reasonSoft: Color
    let focusRing: Color
    let chartColors: [Color]
    let chartAxis: Color
    let chartTooltipBg: Color
    let chartTooltipFg: Color
    let chartTooltipBorder: Color
    let terminalBg: Color
    let terminalFg: Color
    let displayFamily: String
    let monoFamily: String
    let sansFamily: String
    let isHighContrast: Bool
    let buttonRadius: CGFloat
    let inputRadius: CGFloat
    let badgeRadius: CGFloat
    let fastDuration: TimeInterval
    let mediumDuration: TimeInterval
    let slowDuration: TimeInterval
    let radiusSm: CGFloat
    let radiusMd: CGFloat
    let radiusLg: CGFloat

    /// System colors keep the shell usable if the bundled engine cannot initialize.
    init(from snapshot: FerroThemeSnapshot? = nil) {
        let tokens = snapshot?.tokens
        id = snapshot?.id ?? "system"
        name = snapshot?.name ?? "System"
        colorScheme = snapshot.map { $0.mode == .light ? .light : .dark }
        isHighContrast = snapshot?.mode == .highContrast
        canvas = tokens.map { Color(ferroHex: $0.bgCanvas) } ?? Color(nsColor: .windowBackgroundColor)
        surface = tokens.map { Color(ferroHex: $0.bgSurface) } ?? Color(nsColor: .controlBackgroundColor)
        rail = tokens.map { Color(ferroHex: $0.bgRail) } ?? Color(nsColor: .windowBackgroundColor)
        elevated = tokens.map { Color(ferroHex: $0.bgElevated) } ?? Color(nsColor: .textBackgroundColor)
        borderRow = tokens.map { Color(ferroHex: $0.borderRow) } ?? Color(nsColor: .separatorColor)
        borderSubtle = tokens.map { Color(ferroHex: $0.borderSubtle) } ?? Color(nsColor: .separatorColor)
        borderStrong = tokens.map { Color(ferroHex: $0.borderStrong) } ?? .secondary
        textPrimary = tokens.map { Color(ferroHex: $0.textPrimary) } ?? .primary
        textSecondary = tokens.map { Color(ferroHex: $0.textSecondary) } ?? .secondary
        textMuted = tokens.map { Color(ferroHex: $0.textMuted) } ?? .secondary
        accent = tokens.map { Color(ferroHex: $0.accent) } ?? Color(nsColor: .controlAccentColor)
        accentText = snapshot.map { Color(ferroHex: $0.accentText) } ?? Color(nsColor: .linkColor)
        accentFg = tokens.map { Color(ferroHex: $0.accentFg) } ?? Color(nsColor: .selectedMenuItemTextColor)
        accentSoft = tokens.map { Color(ferroHex: $0.accentSoft) } ?? Color(nsColor: .controlAccentColor).opacity(0.14)
        success = tokens.map { Color(ferroHex: $0.success) } ?? Color(nsColor: .systemGreen)
        successSoft = tokens.map { Color(ferroHex: $0.successSoft) } ?? Color(nsColor: .systemGreen).opacity(0.14)
        warning = tokens.map { Color(ferroHex: $0.warning) } ?? Color(nsColor: .systemOrange)
        warningSoft = tokens.map { Color(ferroHex: $0.warningSoft) } ?? Color(nsColor: .systemOrange).opacity(0.14)
        danger = tokens.map { Color(ferroHex: $0.danger) } ?? Color(nsColor: .systemRed)
        dangerSoft = tokens.map { Color(ferroHex: $0.dangerSoft) } ?? Color(nsColor: .systemRed).opacity(0.14)
        reason = tokens.map { Color(ferroHex: $0.reason) } ?? Color(nsColor: .systemPurple)
        reasonSoft = tokens.map { Color(ferroHex: $0.reasonSoft) } ?? Color(nsColor: .systemPurple).opacity(0.14)
        focusRing = tokens.map { Color(ferroHex: $0.focusRing) } ?? Color(nsColor: .keyboardFocusIndicatorColor)
        chartColors = tokens.map {
            [$0.chartSeries1, $0.chartSeries2, $0.chartSeries3, $0.chartSeries4,
             $0.chartSeries5, $0.chartSeries6, $0.chartSeries7, $0.chartSeries8].map { Color(ferroHex: $0) }
        } ?? [NSColor.controlAccentColor, .systemTeal, .systemGreen, .systemYellow,
              .systemOrange, .systemPink, .systemPurple, .systemBrown].map { Color(nsColor: $0) }
        chartAxis = tokens.map { Color(ferroHex: $0.chartAxis) } ?? .secondary
        chartTooltipBg = tokens.map { Color(ferroHex: $0.chartTooltipBg) } ?? Color(nsColor: .textBackgroundColor)
        chartTooltipFg = tokens.map { Color(ferroHex: $0.chartTooltipFg) } ?? .primary
        chartTooltipBorder = tokens.map { Color(ferroHex: $0.chartTooltipBorder) } ?? .secondary
        terminalBg = tokens.map { Color(ferroHex: $0.terminalBg) } ?? Color(nsColor: .textBackgroundColor)
        terminalFg = tokens.map { Color(ferroHex: $0.terminalFg) } ?? .primary
        displayFamily = Self.installedFamily(in: tokens?.fontDisplay)
        monoFamily = Self.installedFamily(in: tokens?.fontMono)
        sansFamily = Self.installedFamily(in: tokens?.fontSans)
        // The same steps as the engine's RadiusScale, so a radius of 0 is square everywhere.
        radiusSm = CGFloat(tokens?.radiusSm ?? 4)
        radiusMd = radiusSm * 2
        radiusLg = radiusSm * 3
        buttonRadius = CGFloat(tokens?.atomButtonRadiusPx ?? 4)
        inputRadius = CGFloat(tokens?.atomInputRadiusPx ?? 4)
        badgeRadius = CGFloat(tokens?.atomBadgeRadiusPx ?? 4)
        spaceXs = Self.space(tokens?.spaceXs, usual: 4)
        spaceSm = Self.space(tokens?.spaceSm, usual: 8)
        spaceMd = Self.space(tokens?.spaceMd, usual: 12)
        spaceLg = Self.space(tokens?.spaceLg, usual: 16)
        spaceXl = Self.space(tokens?.spaceXl, usual: 24)
        let still = snapshot?.reducedMotion ?? true
        reducedMotion = still
        fastDuration = still ? 0 : Double(tokens?.durFastMs ?? 0) / 1000
        mediumDuration = still ? 0 : Double(tokens?.durMedMs ?? 0) / 1000
        slowDuration = still ? 0 : Double(tokens?.durSlowMs ?? 0) / 1000
    }

    /// Themes may ask for up to 128 points. Twice the usual step keeps every window usable.
    private static func space(_ value: Int?, usual: CGFloat) -> CGFloat {
        value.map { min(CGFloat($0), usual * 2) } ?? usual
    }

    private static let systemFamilies: Set<String> = [
        "-apple-system", "blinkmacsystemfont", "system-ui", "ui-sans-serif", "ui-monospace",
        "sans-serif", "monospace", "sf pro", "sf mono",
    ]

    /// The first usable family of a CSS font list. Empty means the system font.
    static func installedFamily(in list: String?) -> String {
        for part in (list ?? "").split(separator: ",") {
            let name = part.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if systemFamilies.contains(name.lowercased()) { return "" }
            if ThemeFonts.isInstalled(name) { return name }
        }
        return ""
    }

    /// Corners of small marks such as chart bars. They keep their own size but turn square with the theme.
    func radius(upTo limit: CGFloat) -> CGFloat { min(limit, radiusLg) }

    /// Panel padding, widened when needed so content stays inside a very round corner.
    func panelInset(_ padding: CGFloat) -> CGFloat { max(padding, radiusLg * 0.3) }

    /// No animation when the theme's duration is zero or motion is reduced.
    var fastAnimation: Animation? { fastDuration > 0 ? .easeOut(duration: fastDuration) : nil }
    var mediumAnimation: Animation? { mediumDuration > 0 ? .easeOut(duration: mediumDuration) : nil }

    /// One pass of the busy bar. The usual slow step of 400 ms gives 1.25 s, and the limits avoid flicker.
    var sweepAnimation: Animation? {
        guard slowDuration > 0 else { return nil }
        return .easeInOut(duration: min(2.5, max(0.8, slowDuration * 3.125))).repeatForever(autoreverses: false)
    }

    func tint(_ tone: StatusTone) -> Color {
        switch tone {
        case .neutral: textMuted
        case .accent: accent
        case .success: success
        case .warning: warning
        case .danger: danger
        }
    }

    func soft(_ tone: StatusTone) -> Color {
        switch tone {
        case .neutral: elevated
        case .accent: accentSoft
        case .success: successSoft
        case .warning: warningSoft
        case .danger: dangerSoft
        }
    }

    func chartSeries(_ index: Int) -> Color { chartColors[index % chartColors.count] }

    func displayFont(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if !displayFamily.isEmpty {
            return .custom(displayFamily, size: size).weight(weight)
        }
        return .system(size: size, weight: weight)
    }

    func monoFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if !monoFamily.isEmpty {
            return .custom(monoFamily, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    func bodyFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if !sansFamily.isEmpty { return .custom(sansFamily, size: size).weight(weight) }
        return .system(size: size, weight: weight)
    }

    /// Tabular numerals in the body family for metrics and counts (avoids Syne Bold's tiny geometric `0` looking like `o`).
    func numericFont(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        bodyFont(size, weight: weight).monospacedDigit()
    }

    /// Crisp adaptive panel border ensuring strong edge definition in Light and High Contrast modes.
    var panelBorder: Color {
        isHighContrast ? borderStrong : (isDark ? borderSubtle : borderStrong.opacity(0.75))
    }

    /// Adaptive interactive control border for buttons, pickers, and inputs.
    var controlBorder: Color {
        isHighContrast ? borderStrong : (isDark ? borderStrong.opacity(0.8) : borderStrong)
    }

    /// Rounds meter ends. A usual theme gives full caps and a square theme gives flat ends.
    var meterShape: RoundedRectangle { RoundedRectangle(cornerRadius: radiusMd, style: .circular) }

    /// Adaptive capacity meter track background visible in Dark, Light, and High Contrast themes.
    var meterTrack: Color {
        isHighContrast ? elevated : (isDark ? canvas : borderSubtle)
    }
}

private struct UiThemeStyleKey: EnvironmentKey {
    static let defaultValue = UiThemeStyle.system
}

extension EnvironmentValues {
    var uiTheme: UiThemeStyle {
        get { self[UiThemeStyleKey.self] }
        set { self[UiThemeStyleKey.self] = newValue }
    }
}

extension Color {
    init(ferroHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Unthemed Structural Primitives (Re-themed solely via @Environment(\.uiTheme))

struct SurfacePanel<Content: View>: View {
    @Environment(\.uiTheme) private var theme
    var elevated: Bool = false
    var highlighted: Bool = false
    /// A list beside the main content, drawn on the theme's sidebar color.
    var rail: Bool = false
    var padding: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let baseStroke: CGFloat = theme.isHighContrast ? 1.5 : 1
        let activeStroke: CGFloat = theme.isHighContrast ? 2 : 1.5
        content()
            .padding(theme.panelInset(padding ?? theme.spaceLg))
            .background(
                RoundedRectangle(cornerRadius: theme.radiusLg, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: rail
                                ? [theme.rail, theme.rail]
                                : elevated
                                ? [theme.elevated, theme.surface]
                                : (theme.isDark
                                    ? [theme.surface, theme.canvas.opacity(0.92)]
                                    : [theme.surface, theme.surface]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: theme.isDark ? Color.clear : theme.textPrimary.opacity(0.045), radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusLg, style: .continuous)
                    .strokeBorder(
                        highlighted ? theme.accent.opacity(theme.isHighContrast ? 1.0 : 0.85) : theme.panelBorder,
                        lineWidth: highlighted ? activeStroke : baseStroke
                    )
            )
    }
}

/// Fill and border of a text field, with the theme's focus ring while typing.
private struct InputChrome: ViewModifier {
    @Environment(\.uiTheme) private var theme
    @FocusState private var isFocused: Bool
    let fill: Color?
    let border: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
        content
            .focused($isFocused)
            .background(shape.fill(fill ?? (theme.isDark ? theme.canvas : theme.surface)))
            .overlay(
                shape.strokeBorder(
                    isFocused ? theme.focusRing : (border ?? theme.controlBorder),
                    lineWidth: isFocused ? 2 : (theme.isHighContrast ? 1.5 : 1)
                )
                .allowsHitTesting(false)
            )
    }
}

extension View {
    func inputChrome(fill: Color? = nil, border: Color? = nil) -> some View {
        modifier(InputChrome(fill: fill, border: border))
    }
}

struct PrimaryActionButton: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    var icon: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            guard !disabled else { return }
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(title)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(theme.bodyFont(13, weight: .semibold))
            .foregroundStyle(disabled ? theme.textMuted : theme.accentFg)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                    .fill(disabled ? theme.surface : theme.accent)
                    .shadow(color: disabled ? Color.clear : theme.accent.opacity(theme.isDark ? 0.35 : 0.18), radius: 8, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                    .strokeBorder(disabled ? theme.panelBorder : Color.clear, lineWidth: theme.isHighContrast ? 1.5 : 1)
            )
        }
        .buttonStyle(.wholeArea)
        .allowsHitTesting(!disabled)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(disabled ? "Disabled" : ""))
    }
}

struct SecondaryActionButton: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    var icon: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            guard !disabled else { return }
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11.5, weight: .medium)) }
                Text(title)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .font(theme.bodyFont(12.5, weight: .medium))
            .foregroundStyle(disabled ? theme.textMuted : theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                    .fill(disabled ? theme.surface : (theme.isDark ? theme.elevated : theme.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                    .strokeBorder(disabled ? theme.panelBorder : theme.controlBorder, lineWidth: theme.isHighContrast ? 1.5 : 1)
            )
        }
        .buttonStyle(.wholeArea)
        .allowsHitTesting(!disabled)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(disabled ? "Disabled" : ""))
    }
}

struct ThemedMenuOption<T: Hashable>: Identifiable {
    let value: T
    let label: String
    var detail: String? = nil
    var id: T { value }
}

extension ThemedMenuOption: Sendable where T: Sendable {}

struct ThemedMenuPicker<T: Hashable>: View {
    @Environment(\.uiTheme) private var theme
    let selection: T
    let options: [ThemedMenuOption<T>]
    var icon: String? = nil
    var fallbackLabel: String? = nil
    var width: CGFloat? = nil
    var minWidth: CGFloat? = nil
    var maxWidth: CGFloat? = nil
    var disabled: Bool = false
    let onSelect: (T) -> Void

    @State private var isOpen: Bool = false
    @State private var isTriggerHovered: Bool = false

    private var selectedLabel: String {
        if let match = options.first(where: { $0.value == selection }) {
            return match.label
        }
        return fallbackLabel ?? options.first?.label ?? "Select"
    }

    private var popoverWidth: CGFloat {
        let hasDetails = options.contains { ($0.detail?.isEmpty == false) }
        let longestLabel = options.map { $0.label.count }.max() ?? 10
        let estimated = CGFloat(longestLabel) * 7.6 + 56
        let base = max(width ?? minWidth ?? 148, estimated)
        return min(280, max(hasDetails ? 228 : 156, base))
    }

    var body: some View {
        Button {
            guard !disabled else { return }
            withAnimation(theme.fastAnimation) {
                isOpen.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(disabled ? theme.textMuted : (isOpen ? theme.accent : theme.textSecondary))
                }
                Text(selectedLabel)
                    .font(theme.bodyFont(12.5, weight: .medium))
                    .foregroundStyle(disabled ? theme.textMuted : theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if width != nil {
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOpen ? theme.accent : theme.textMuted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(theme.fastAnimation, value: isOpen)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(width: width)
            .frame(minWidth: width == nil ? minWidth : nil, maxWidth: width == nil ? maxWidth : nil)
            .background(
                RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
                    .fill(disabled ? theme.surface : (theme.isDark ? theme.elevated : theme.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous)
                    .strokeBorder(
                        disabled
                            ? theme.panelBorder
                            : (isOpen ? theme.accent : (isTriggerHovered ? theme.accent.opacity(theme.isHighContrast ? 0.9 : 0.65) : theme.controlBorder)),
                        lineWidth: (isOpen || theme.isHighContrast) ? 1.5 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: theme.inputRadius, style: .continuous))
        }
        .buttonStyle(.wholeArea)
        .onHover { isTriggerHovered = $0 }
        .fixedSize(horizontal: width == nil && maxWidth == nil, vertical: true)
        .layoutPriority(1)
        .allowsHitTesting(!disabled)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ThemedMenuPopoverPanel(
                selection: selection,
                options: options,
                panelWidth: popoverWidth
            ) { chosen in
                onSelect(chosen)
                withAnimation(theme.fastAnimation) {
                    isOpen = false
                }
            }
            .environment(\.uiTheme, theme)
            .preferredColorScheme(theme.colorScheme)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(theme.surface)
        }
    }
}

private struct ThemedMenuPopoverPanel<T: Hashable>: View {
    @Environment(\.uiTheme) private var theme
    let selection: T
    let options: [ThemedMenuOption<T>]
    let panelWidth: CGFloat
    let onSelect: (T) -> Void

    var body: some View {
        Group {
            if options.count > 8 {
                ScrollView {
                    rowsContent
                }
                .frame(maxHeight: 280)
            } else {
                rowsContent
            }
        }
        .padding(6)
        .frame(width: panelWidth)
        .background(
            RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusMd, style: .continuous)
                .strokeBorder(theme.borderStrong, lineWidth: theme.isHighContrast ? 1.5 : 1)
        )
        .padding(2)
        .background(theme.surface)
    }

    private var rowsContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(options) { opt in
                ThemedMenuPopoverRow(
                    option: opt,
                    isSelected: opt.value == selection
                ) {
                    onSelect(opt.value)
                }
            }
        }
    }
}

private struct ThemedMenuPopoverRow<T: Hashable>: View {
    @Environment(\.uiTheme) private var theme
    let option: ThemedMenuOption<T>
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: theme.radius(upTo: 1.5), style: .continuous)
                    .fill(isSelected ? theme.accent : Color.clear)
                    .frame(width: 2.5, height: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                        .font(theme.bodyFont(12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.textPrimary : (isHovered ? theme.textPrimary : theme.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail)
                            .font(theme.monoFont(10.5))
                            .foregroundStyle(isSelected ? theme.textSecondary : theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 10)

                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 14)
            }
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.accentSoft
                            : (isHovered ? theme.elevated : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous)
                    .strokeBorder(
                        isSelected && theme.isHighContrast ? theme.accent : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: theme.radiusSm, style: .continuous))
        }
        .buttonStyle(.wholeArea)
        .onHover { isHovered = $0 }
    }
}

struct ThemedSegmentedControl<T: Hashable>: View {
    @Environment(\.uiTheme) private var theme
    let selection: T
    let options: [ThemedMenuOption<T>]
    let onSelect: (T) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { opt in
                let active = opt.value == selection
                Button { onSelect(opt.value) } label: {
                    Text(opt.label)
                        .font(theme.bodyFont(12, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                                .fill(active ? (theme.isDark ? theme.elevated : theme.surface) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                                .strokeBorder(active ? theme.accent : Color.clear, lineWidth: theme.isHighContrast ? 1.5 : 1)
                        )
                }
                .buttonStyle(.wholeArea)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                .fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
                .strokeBorder(theme.panelBorder, lineWidth: theme.isHighContrast ? 1.5 : 1)
        )
    }
}

struct ThemedSwitch: View {
    @Environment(\.uiTheme) private var theme
    let isOn: Bool
    var disabled: Bool = false
    var accessibilityLabel: String = "Toggle"
    let action: () -> Void
    @State private var isHovered: Bool = false

    private let trackWidth: CGFloat = 38
    private let trackHeight: CGFloat = 22
    private let thumbSize: CGFloat = 16

    var body: some View {
        Button {
            guard !disabled else { return }
            action()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(
                        disabled
                            ? theme.surface
                            : (isOn ? theme.accent : theme.elevated)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                disabled
                                    ? theme.panelBorder
                                    : (isOn
                                        ? (theme.isHighContrast ? theme.textPrimary : theme.accent)
                                        : (isHovered ? theme.textSecondary : theme.borderStrong)),
                                lineWidth: theme.isHighContrast ? 1.5 : 1
                            )
                    )

                Circle()
                    .fill(
                        disabled
                            ? theme.textMuted
                            : (isOn
                                ? theme.accentFg
                                : (theme.isDark ? theme.textPrimary : theme.surface))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isOn ? Color.clear : theme.borderStrong.opacity(theme.isDark ? 0.5 : 0.9),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(color: theme.canvas.opacity(theme.isDark ? 0.45 : 0.18), radius: 2, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .padding(3)
            }
            .frame(width: trackWidth, height: trackHeight)
            .contentShape(Capsule(style: .continuous))
            .animation(theme.fastAnimation, value: isOn)
        }
        .buttonStyle(.wholeArea)
        .onHover { isHovered = $0 }
        .allowsHitTesting(!disabled)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(Text(disabled ? "Disabled" : (isOn ? "On" : "Off")))
        .accessibilityAddTraits(.isButton)
    }
}

struct ProportionalBarShape: Shape {
    let fraction: Double
    var minWidth: CGFloat = 4
    var cornerRadius: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0, fraction > 0 else { return Path() }
        let clamped = min(1.0, max(0.0, fraction))
        let width = min(rect.width, max(minWidth, rect.width * CGFloat(clamped)))
        let barRect = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        if cornerRadius > 0 {
            return Path(roundedRect: barRect, cornerRadius: cornerRadius, style: .continuous)
        }
        return Path(barRect)
    }
}

struct RadialMeterControl: View {
    @Environment(\.uiTheme) private var theme
    let fraction: Double
    let primaryValue: String
    let subtitle: String
    let detail: String

    var body: some View {
        ZStack {
            Circle()
                .stroke(theme.meterTrack, lineWidth: 18)
            Circle()
                .stroke(theme.borderStrong.opacity(theme.isHighContrast ? 0.85 : 0.45), style: StrokeStyle(lineWidth: 2, dash: [2, 6]))
                .padding(-12)
            Circle()
                .trim(from: 0, to: CGFloat(max(0.03, min(1.0, fraction))))
                .stroke(
                    AngularGradient(
                        colors: theme.isHighContrast
                            ? [theme.accent.opacity(0.85), theme.accent, theme.accent]
                            : [theme.accent.opacity(0.55), theme.accent, theme.danger],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: theme.accent.opacity(theme.isDark ? 0.45 : 0.15), radius: 10)
            VStack(spacing: 4) {
                Text(primaryValue)
                    .font(theme.numericFont(32, weight: .bold))
                    .foregroundStyle(theme.textPrimary)
                Text(subtitle)
                    .font(theme.bodyFont(12.5, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                Text(detail)
                    .font(theme.monoFont(11))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .frame(width: 224, height: 224)
    }
}

struct StrataMeterRow: View {
    @Environment(\.uiTheme) private var theme
    let icon: String
    let title: String
    let subtitle: String
    let estimate: String
    let fillFraction: Double
    let isOn: Bool
    let onToggle: () -> Void

    var body: some View {
        SurfacePanel(elevated: false, highlighted: false, padding: 14) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isOn ? theme.textPrimary : theme.textMuted)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(theme.displayFont(14.5, weight: .bold))
                                .foregroundStyle(theme.textPrimary)
                            Text(subtitle)
                                .font(theme.bodyFont(11.5))
                                .foregroundStyle(theme.textMuted)
                        }
                        Spacer()
                        Text(estimate)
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
                ThemedSwitch(isOn: isOn, accessibilityLabel: title, action: onToggle)
            }
        }
    }
}

struct ScreenProgressState: Sendable, Equatable {
    let isActive: Bool
    let fraction: Double?

    static let idle = ScreenProgressState(isActive: false, fraction: nil)
}

/// Smooth, GPU-composited hairline progress bar docked strictly as a top overlay (0 pt layout shift).
/// Uses pure CoreAnimation SwiftUI transitions and stops repeating animations completely when idle.
struct FerroOverlayProgressBar: View {
    @Environment(\.uiTheme) private var theme
    let state: ScreenProgressState
    @State private var sweepPhase: Bool = false

    var body: some View {
        ZStack(alignment: .leading) {
            if state.isActive {
                Rectangle()
                    .fill(theme.accent.opacity(theme.isHighContrast ? 0.30 : 0.14))
                    .frame(height: 3)

                GeometryReader { geo in
                    let totalWidth = max(1, geo.size.width)
                    if let rawFraction = state.fraction {
                        let clamped = min(1.0, max(0.02, rawFraction))
                        theme.meterShape
                            .fill(
                                LinearGradient(
                                    colors: [theme.accent.opacity(0.65), theme.accent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: totalWidth * CGFloat(clamped), height: 3)
                            .animation(theme.mediumAnimation, value: clamped)
                    } else if theme.sweepAnimation == nil {
                        Rectangle().fill(theme.accent)
                    } else {
                        let barWidth = max(72, totalWidth * 0.28)
                        theme.meterShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        theme.accent.opacity(0.0),
                                        theme.accent.opacity(0.92),
                                        theme.accent,
                                        theme.accent.opacity(0.0),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: barWidth, height: 3)
                            .offset(x: sweepPhase ? totalWidth : -barWidth)
                            .animation(
                                theme.sweepAnimation,
                                value: sweepPhase
                            )
                            .onAppear {
                                sweepPhase = false
                                DispatchQueue.main.async {
                                    if state.isActive {
                                        sweepPhase = true
                                    }
                                }
                            }
                            .onDisappear {
                                sweepPhase = false
                            }
                    }
                }
                .frame(height: 3)
                .clipped()
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 3)
        .allowsHitTesting(false)
        .animation(theme.mediumAnimation, value: state.isActive)
    }
}

extension View {
    func ferroScreenProgressOverlay(_ state: ScreenProgressState) -> some View {
        overlay(alignment: .top) {
            FerroOverlayProgressBar(state: state)
        }
    }
}

func ferroIconImage() -> NSImage? {
    guard let url = Bundle.module.url(forResource: "ferro-icon-512", withExtension: "png") else { return nil }
    return NSImage(contentsOf: url)
}
