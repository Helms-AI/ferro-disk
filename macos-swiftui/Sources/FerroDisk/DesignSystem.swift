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
    private(set) var canvas: Color
    let rail: Color
    private(set) var surface: Color
    private(set) var elevated: Color
    private(set) var borderRow: Color
    private(set) var borderSubtle: Color
    private(set) var borderStrong: Color
    private(set) var textPrimary: Color
    private(set) var textSecondary: Color
    private(set) var textMuted: Color
    /// For icons, fills, borders and large numbers. Small words and links use `accentText`.
    private(set) var accent: Color
    private(set) var accentText: Color
    private(set) var accentFg: Color
    private(set) var accentSoft: Color
    private(set) var success: Color
    private(set) var successSoft: Color
    private(set) var warning: Color
    private(set) var warningSoft: Color
    private(set) var danger: Color
    private(set) var dangerSoft: Color
    let reason: Color
    let reasonSoft: Color
    let focusRing: Color
    private(set) var chartColors: [Color]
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
    /// What the theme's style file sets. Empty without one.
    let chosen: ThemeStyleValues
    /// Words that people click.
    private(set) var link: Color
    /// Behind the content of a window or sheet.
    private(set) var backdrop: Color
    /// The color of a hovered, pressed or selected row, when the style file sets one.
    private(set) var stateFill: Color?
    private var selectionStandsOut = false
    private let hoverColors: StateColors?
    private let pressedColors: StateColors?
    private let selectedColors: StateColors?
    private let overlayColors: StateColors?

    /// System colors keep the shell usable if the bundled engine cannot initialize.
    init(from snapshot: FerroThemeSnapshot? = nil) {
        let tokens = snapshot?.tokens
        let chosen = ThemeStyleValues(snapshot?.style)
        self.chosen = chosen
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
        radiusMd = chosen.radiusMd ?? radiusSm * 2
        radiusLg = chosen.radiusLg ?? radiusSm * 3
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
        link = chosen.link ?? accentText
        backdrop = canvas
        let words = StateColors(
            fill: surface, textPrimary: textPrimary, textSecondary: textSecondary, textMuted: textMuted, accent: accent,
            accentText: accentText, accentFg: accentFg, link: link, success: success, warning: warning, danger: danger
        )
        hoverColors = chosen.hoverBg.map { words.readable(on: $0) }
        pressedColors = chosen.pressedBg.map { words.readable(on: $0) }
        overlayColors = chosen.overlayBg.map { words.readable(on: $0) }
        selectedColors = chosen.selection.map { words.readable(on: $0.fill, text: $0.text) }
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
    var fastAnimation: Animation? { animation(fastDuration) }
    var mediumAnimation: Animation? { animation(mediumDuration) }

    private func animation(_ duration: TimeInterval) -> Animation? {
        guard duration > 0 else { return nil }
        return chosen.motionCurve?.animation(duration: duration) ?? .easeOut(duration: duration)
    }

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

    /// The display face as it is, for the wordmark. Headings use `.heading`.
    func displayFont(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if !displayFamily.isEmpty {
            return .custom(displayFamily, size: size).weight(weight)
        }
        return .system(size: size, weight: weight)
    }

    func monoFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let size = codeSize(size), weight = labelWeight(weight)
        if !monoFamily.isEmpty {
            return .custom(monoFamily, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: .monospaced)
    }

    func bodyFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        sansFont(textSize(size), weight: labelWeight(weight))
    }

    private func sansFont(_ size: CGFloat, weight: Font.Weight) -> Font {
        if !sansFamily.isEmpty { return .custom(sansFamily, size: size).weight(weight) }
        return .system(size: size, weight: weight)
    }

    /// Tabular numerals in the body family for metrics and counts (avoids Syne Bold's tiny geometric `0` looking like `o`).
    /// Large figures keep their size, because their panels are built around them.
    func numericFont(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        (size < 16 ? bodyFont(size, weight: weight) : sansFont(size, weight: weight)).monospacedDigit()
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

// MARK: - Values that a style file may replace

/// Colors for what stands on a fill from the style file.
private struct StateColors: Sendable, Equatable {
    var fill: Color
    var textPrimary: Color
    var textSecondary: Color
    var textMuted: Color
    var accent: Color
    var accentText: Color
    var accentFg: Color
    var link: Color
    var success: Color
    var warning: Color
    var danger: Color

    /// The engine checks only the main text on these fills. Any other color that is hard to read turns into it.
    func readable(on fill: Color, text: Color? = nil) -> StateColors {
        let main = text ?? textPrimary
        func keep(_ color: Color, _ minimum: Double = 4.5) -> Color {
            ThemeContrast.ratio(color, fill) >= minimum ? color : main
        }
        var colors = self
        colors.fill = fill
        colors.textPrimary = main
        colors.textSecondary = text == nil ? keep(textSecondary) : main
        colors.textMuted = text == nil ? keep(textMuted) : main
        colors.accent = keep(accent, 3)
        colors.accentFg = colors.accent == accent ? accentFg : fill
        colors.accentText = keep(accentText)
        colors.link = keep(link)
        colors.success = keep(success)
        colors.warning = keep(warning)
        colors.danger = keep(danger)
        return colors
    }
}

extension UiThemeStyle {
    // MARK: Text

    /// The app's 13-point text is the theme's body text, and its 11-point text is the caption.
    func textSize(_ size: CGFloat) -> CGFloat {
        let body = chosen.bodySize ?? 13
        guard size < 12 else { return size * body / 13 }
        return min(size * (chosen.captionSize ?? 11) / 11, max(size, 12 * body / 13))
    }

    /// The app's 12-point fixed-width text is the theme's code text.
    func codeSize(_ size: CGFloat) -> CGFloat {
        if let code = chosen.codeSize { return size * code / 12 }
        return size < 12 ? textSize(size) : size
    }

    /// The app's 20-point heading is the theme's heading. Small headings never fall below body text.
    func headingSize(_ size: CGFloat) -> CGFloat {
        max(size * (chosen.headingSize ?? 20) / 20, min(size, textSize(13)))
    }

    func headingFont(_ size: CGFloat) -> Font {
        displayFont(headingSize(size), weight: chosen.headingWeight.map(Self.fontWeight) ?? .bold)
    }

    func headingTracking(_ size: CGFloat) -> CGFloat { (chosen.headingTracking ?? 0) * headingSize(size) }

    func headingLineSpacing(_ size: CGFloat) -> CGFloat {
        chosen.headingLineHeight.map { Self.lineSpacing($0, size: headingSize(size)) } ?? 0
    }

    /// Space between the lines of ordinary text.
    var bodyLineSpacing: CGFloat { lineSpacing(0) }

    func lineSpacing(_ usual: CGFloat) -> CGFloat {
        chosen.bodyLineHeight.map { Self.lineSpacing($0, size: textSize(13)) } ?? usual
    }

    /// A font line is already about 1.2 times its size.
    private static func lineSpacing(_ height: CGFloat, size: CGFloat) -> CGFloat { max(0, (height - 1.2) * size) }

    /// Medium text is a label. Semibold marks the label in use, so it is never the lighter one.
    private func labelWeight(_ weight: Font.Weight) -> Font.Weight {
        guard let label = chosen.labelWeight else { return weight }
        if weight == .medium { return Self.fontWeight(label) }
        return weight == .semibold ? Self.fontWeight(max(600, label)) : weight
    }

    private static func fontWeight(_ css: Int) -> Font.Weight {
        switch css {
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
    }

    /// A row that holds a fixed number of lines grows with larger text, and never shrinks.
    func controlHeight(_ usual: CGFloat) -> CGFloat { usual * max(1, textSize(13) / 13, textSize(11) / 11) }

    /// A column of numbers grows with larger text, and never shrinks.
    func textWidth(_ usual: CGFloat) -> CGFloat { usual * max(1, textSize(12) / 12, codeSize(12) / 12, codeSize(11) / 11) }

    /// The width of a menu. Labels heavier than the usual medium weight need more room, about 6% for each step.
    func menuWidth(_ usual: CGFloat) -> CGFloat {
        textWidth(usual) * (1 + CGFloat(max(0, (chosen.labelWeight ?? 500) - 500)) / 100 * 0.06)
    }

    /// Whether text may be wider than usual, because the style file sets its size, weight or spacing.
    var changesText: Bool {
        enlargesText || chosen.labelWeight != nil || chosen.headingWeight != nil || chosen.headingSize != nil || chosen.headingTracking != nil
    }

    /// Whether the style file makes any text larger than usual.
    var enlargesText: Bool { textWidth(1) > 1 || headingSize(20) > 20 }

    /// The width of a side panel. It grows with larger text, but leaves the list beside it enough room.
    func sidePanelWidth(_ usual: CGFloat) -> CGFloat { min(textWidth(usual), usual * 1.2) }

    // MARK: Icons

    func iconFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: iconSize(size), weight: iconWeight ?? weight)
    }

    /// For an icon that usually takes the weight and size of the text beside it.
    func iconFont(inline size: CGFloat) -> Font {
        iconWeight.map { .system(size: iconSize(size), weight: $0) } ?? bodyFont(size)
    }

    /// Icons follow larger text a little. They stand in frames of a fixed size.
    private func iconSize(_ size: CGFloat) -> CGFloat { size * min(1.15, max(1, textSize(13) / 13)) }

    private var iconWeight: Font.Weight? {
        chosen.iconStroke.map {
            switch $0 {
            case ..<1.25: .light
            case ..<1.45: .regular
            case ..<1.65: .medium
            case ..<1.9: .semibold
            case ..<2.2: .bold
            default: .heavy
            }
        }
    }

    // MARK: Borders and shadows

    /// Edges of panels, buttons and menus. High contrast never gets a thinner one.
    var borderWidth: CGFloat { isHighContrast ? max(1.5, chosen.borderWidth ?? 0) : (chosen.borderWidth ?? 1) }

    /// The edge of a selected button or row.
    var selectedBorder: CGFloat { stateBorder(isHighContrast ? 1.5 : 1) }

    /// Edges of small tags and boxes.
    var hairline: CGFloat { chosen.borderWidth ?? 1 }

    /// A text box keeps an edge when the theme has no borders.
    var fieldBorder: CGFloat { max(1, borderWidth) }

    /// The edge that marks a selected or highlighted item, which every theme needs.
    func stateBorder(_ usual: CGFloat) -> CGFloat { max(usual, chosen.borderWidth ?? 0) }

    /// A search or prompt box has a thin gray outline in every theme. Other fields show the focus ring.
    func outline(of kind: TextBoxKind, isFocused: Bool, usual: Color) -> (color: Color, width: CGFloat) {
        switch kind {
        case .search: (isFocused ? textMuted : usual, isHighContrast ? 1.5 : 1)
        case .field: isFocused ? (focusRing, chosen.focusRingWidth ?? 2) : (usual, fieldBorder)
        }
    }

    func shadow(_ level: ThemeShadow.Level) -> ThemeShadow {
        if let shadow = chosen.shadow {
            let (share, radius, y): (Double, CGFloat, CGFloat) = switch level {
            case .control: (0.4, 3, 1)
            case .panel: (0.4, 8, 2)
            case .tooltip: (0.8, 8, 3)
            case .floating: (1, 16, 6)
            }
            let strength = shadow.strength * share
            return ThemeShadow(color: strength > 0 ? shadow.color.opacity(strength) : .clear, radius: radius, y: y)
        }
        return switch level {
        case .control: ThemeShadow(color: accent.opacity(isDark ? 0.35 : 0.18), radius: 8, y: 2)
        case .panel: ThemeShadow(color: isDark ? .clear : textPrimary.opacity(0.045), radius: 6, y: 2)
        case .tooltip: ThemeShadow(color: canvas.opacity(0.45), radius: 8, y: 3)
        case .floating: ThemeShadow(color: Color(.sRGBLinear, white: 0, opacity: 0.33), radius: 10, y: 4)
        }
    }

    /// Light around a meter. A theme without shadows has no glow.
    func glow(_ color: Color) -> Color { chosen.shadow?.strength == 0 ? .clear : color }

    // MARK: States

    /// The theme for the content of a row or button in this state.
    func drawn(_ state: ControlState) -> UiThemeStyle {
        var style = self
        style.stateFill = nil
        style.selectionStandsOut = false
        let colors: StateColors? = switch state {
        case .normal: nil
        case .hovered: hoverColors
        case .pressed: pressedColors
        case .selected: selectedColors
        }
        guard let colors else { return style }
        style.stateFill = colors.fill
        style.take(colors)
        if state == .selected {
            style.selectionStandsOut = ThemeContrast.ratio(colors.fill, canvas) >= 3
            // Boxes and tags inside the row share its fill, so the row's text stays readable on them.
            (style.canvas, style.surface, style.elevated) = (colors.fill, colors.fill, colors.fill)
            (style.accentSoft, style.successSoft, style.warningSoft, style.dangerSoft) = (colors.fill, colors.fill, colors.fill, colors.fill)
            style.chartColors = chartColors.map { ThemeContrast.ratio($0, colors.fill) >= 1.5 ? $0 : colors.textPrimary }
            style.borderStrong = colors.textPrimary.opacity(0.45)
            style.borderSubtle = colors.textPrimary.opacity(0.25)
        }
        return style
    }

    /// The line that marks a selected tab or row. It is left out where the fill already stands out.
    var selectionMark: Color { selectionStandsOut ? .clear : accent }

    /// The row's color from the style file, or the app's own.
    func rowFill(_ usual: Color) -> Color { stateFill ?? usual }

    /// The theme for menus, sheets and messages that open above the window.
    var overlay: UiThemeStyle {
        var style = self
        if let overlayColors {
            style.take(overlayColors)
            style.backdrop = overlayColors.fill
            style.surface = overlayColors.fill
            style.elevated = ThemeContrast.ratio(elevated, overlayColors.fill) > 1.03 ? elevated : canvas
        }
        if let border = chosen.overlayBorder { style.borderStrong = border }
        return style
    }

    private mutating func take(_ colors: StateColors) {
        textPrimary = colors.textPrimary
        textSecondary = colors.textSecondary
        textMuted = colors.textMuted
        accent = colors.accent
        accentText = colors.accentText
        accentFg = colors.accentFg
        link = colors.link
        success = colors.success
        warning = colors.warning
        danger = colors.danger
    }

    /// The style file's look for a disabled control: its usual colors, drawn lighter.
    var fadesDisabledControls: Bool { chosen.disabledOpacity != nil }
    func disabledOpacity(_ usual: Double) -> Double { chosen.disabledOpacity ?? usual }

    /// The size of a button while it is pressed. Reduced motion always wins.
    var pressScale: Double { reducedMotion ? 1 : (chosen.pressScale ?? 1) }

    /// Five colors from little to much, for amounts such as the load of a processor core.
    var chartLevels: [Color]? { chosen.chartLevels }
}

// MARK: - Modifiers that read the theme

private struct HeadingText: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let size: CGFloat
    let usualTracking: CGFloat

    func body(content: Content) -> some View {
        content.font(theme.headingFont(size))
            .tracking(theme.chosen.headingTracking == nil ? usualTracking : theme.headingTracking(size))
            .lineSpacing(theme.headingLineSpacing(size))
    }
}

/// Shrinks one line of text to a fixed space, but only when the style file changes text.
private struct KeptInside: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let width: CGFloat?

    func body(content: Content) -> some View {
        if theme.changesText {
            content.lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: width)
        } else {
            content
        }
    }
}

private struct ThemeShadowModifier: ViewModifier {
    @Environment(\.uiTheme) private var theme
    let level: ThemeShadow.Level

    func body(content: Content) -> some View {
        let shadow = theme.shadow(level)
        content.shadow(color: shadow.color, radius: shadow.radius, y: shadow.y)
    }
}

private struct ThemeRoot: ViewModifier {
    let theme: UiThemeStyle
    let isOverlay: Bool

    func body(content: Content) -> some View {
        content
            .lineSpacing(theme.bodyLineSpacing)
            .environment(\.uiTheme, isOverlay ? theme.overlay : theme)
            .preferredColorScheme(theme.colorScheme)
            .tint(theme.accent)
    }
}

extension View {
    func heading(_ size: CGFloat, tracking: CGFloat = 0) -> some View {
        modifier(HeadingText(size: size, usualTracking: tracking))
    }
    func keptInside(width: CGFloat? = nil) -> some View { modifier(KeptInside(width: width)) }
    func themeShadow(_ level: ThemeShadow.Level) -> some View { modifier(ThemeShadowModifier(level: level)) }
    /// Gives the theme to a window, or to a sheet, menu or message that opens above it.
    func themed(_ theme: UiThemeStyle, isOverlay: Bool = false) -> some View {
        modifier(ThemeRoot(theme: theme, isOverlay: isOverlay))
    }
}

/// Hands its content the theme for its state. Rows draw `theme.rowFill` behind themselves.
struct StateTheme<Content: View>: View {
    @Environment(\.uiTheme) private var theme
    @Environment(\.isControlPressed) private var isPressedFromOutside
    var isSelected: Bool = false
    var isEnabled: Bool = true
    @ViewBuilder let content: (UiThemeStyle) -> Content
    @State private var isHovered = false
    @State private var isPressedInside = false

    private var state: ControlState {
        if isSelected { return .selected }
        guard isEnabled else { return .normal }
        if isPressedFromOutside || isPressedInside { return .pressed }
        return isHovered ? .hovered : .normal
    }

    var body: some View {
        let drawn = theme.drawn(state)
        content(drawn)
            .environment(\.uiTheme, drawn)
            .environment(\.controlPress, theme.chosen.pressedBg == nil ? nil : $isPressedInside)
            .onHover { inside in
                let isHovering = inside && theme.chosen.hoverBg != nil
                if isHovered != isHovering { isHovered = isHovering }
            }
    }
}

private struct ControlPressedKey: EnvironmentKey { static let defaultValue = false }
private struct ControlPressKey: EnvironmentKey { static let defaultValue: Binding<Bool>? = nil }

extension EnvironmentValues {
    /// True inside the label of a button while it is pressed.
    var isControlPressed: Bool {
        get { self[ControlPressedKey.self] }
        set { self[ControlPressedKey.self] = newValue }
    }

    /// Where a button reports a press to the row around it.
    var controlPress: Binding<Bool>? {
        get { self[ControlPressKey.self] }
        set { self[ControlPressKey.self] = newValue }
    }
}

/// The rounded corners of a panel, button or box. A radius that is larger than half the shape gives clean round ends.
struct ThemeCorners: InsettableShape {
    /// The built-in themes stay below this radius, so their corners never change.
    private static let largestUsualRadius: CGFloat = 12

    private let radius: CGFloat
    private var inset: CGFloat = 0

    init(_ radius: CGFloat) { self.radius = radius }

    func path(in rect: CGRect) -> Path {
        // A continuous corner takes about 1.53 times its radius. In a lower shape, a picture of the view
        // (not the screen) shows ticks at the ends, so this uses a plain round corner.
        let fits = radius < Self.largestUsualRadius || radius * 1.53 <= min(rect.width, rect.height) / 2
        return RoundedRectangle(cornerRadius: radius, style: fits ? .continuous : .circular).inset(by: inset).path(in: rect)
    }

    func inset(by amount: CGFloat) -> ThemeCorners {
        var shape = self
        shape.inset += amount
        return shape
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
    /// Set when the whole panel is a prompt box, which has the same gray outline as a search box.
    var promptFocus: Bool? = nil
    var padding: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let prompt = promptFocus.map { theme.outline(of: .search, isFocused: $0, usual: theme.panelBorder) }
        content()
            .padding(theme.panelInset(padding ?? theme.spaceLg))
            .background(
                ThemeCorners(theme.radiusLg)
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
                    .themeShadow(.panel)
            )
            .overlay(
                ThemeCorners(theme.radiusLg)
                    .strokeBorder(
                        highlighted ? theme.accent.opacity(theme.isHighContrast ? 1.0 : 0.85) : (prompt?.color ?? theme.panelBorder),
                        lineWidth: highlighted ? theme.stateBorder(theme.isHighContrast ? 2 : 1.5) : (prompt?.width ?? theme.borderWidth)
                    )
            )
    }
}

/// Fill and border of a text box, with an outline while typing.
private struct InputChrome: ViewModifier {
    @Environment(\.uiTheme) private var theme
    @FocusState private var isFocused: Bool
    let kind: TextBoxKind
    let fill: Color?
    let border: Color?

    func body(content: Content) -> some View {
        let shape = ThemeCorners(theme.inputRadius)
        let outline = theme.outline(of: kind, isFocused: isFocused, usual: border ?? theme.controlBorder)
        content
            .focused($isFocused)
            .background(shape.fill(fill ?? (theme.isDark ? theme.canvas : theme.surface)))
            .overlay(
                shape.strokeBorder(outline.color, lineWidth: outline.width).allowsHitTesting(false)
            )
    }
}

extension View {
    func inputChrome(_ kind: TextBoxKind = .field, fill: Color? = nil, border: Color? = nil) -> some View {
        modifier(InputChrome(kind: kind, fill: fill, border: border))
    }
}

struct PrimaryActionButton: View {
    @Environment(\.uiTheme) private var theme
    let title: String
    var icon: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        let looksOff = disabled && !theme.fadesDisabledControls
        let shadow = theme.shadow(.control)
        Button {
            guard !disabled else { return }
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(theme.iconFont(12, weight: .semibold)) }
                Text(title)
                    .lineLimit(1)
            }
            .minimumScaleFactor(theme.enlargesText ? 0.7 : 1)
            .fixedSize(horizontal: !theme.enlargesText, vertical: false)
            .font(theme.bodyFont(13, weight: .semibold))
            .foregroundStyle(looksOff ? theme.textMuted : theme.accentFg)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                ThemeCorners(theme.buttonRadius)
                    .fill(looksOff ? theme.surface : theme.accent)
                    .shadow(color: disabled ? Color.clear : shadow.color, radius: shadow.radius, y: shadow.y)
            )
            .overlay(
                ThemeCorners(theme.buttonRadius)
                    .strokeBorder(looksOff ? theme.panelBorder : Color.clear, lineWidth: theme.borderWidth)
            )
            .opacity(disabled ? theme.disabledOpacity(1) : 1)
        }
        .buttonStyle(.wholeArea)
        .allowsHitTesting(!disabled)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(disabled ? "Disabled" : ""))
        .layoutPriority(theme.enlargesText ? 1 : 0)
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
            StateTheme(isEnabled: !disabled) { theme in
                let looksOff = disabled && !theme.fadesDisabledControls
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(theme.iconFont(11.5, weight: .medium)) }
                    Text(title)
                        .lineLimit(1)
                }
                .minimumScaleFactor(theme.enlargesText ? 0.7 : 1)
                .fixedSize(horizontal: !theme.enlargesText, vertical: false)
                .font(theme.bodyFont(12.5, weight: .medium))
                .foregroundStyle(looksOff ? theme.textMuted : theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    ThemeCorners(theme.buttonRadius)
                        .fill(theme.rowFill(looksOff ? theme.surface : (theme.isDark ? theme.elevated : theme.surface)))
                )
                .overlay(
                    ThemeCorners(theme.buttonRadius)
                        .strokeBorder(looksOff ? theme.panelBorder : theme.controlBorder, lineWidth: theme.borderWidth)
                )
                .opacity(disabled ? theme.disabledOpacity(1) : 1)
            }
        }
        .buttonStyle(.wholeArea)
        .environment(\.controlPress, nil)
        .allowsHitTesting(!disabled)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(disabled ? "Disabled" : ""))
        .layoutPriority(theme.enlargesText ? 1 : 0)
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
    /// The usual width. It grows with larger text, so the value stays whole.
    var width: CGFloat? = nil
    /// With a width: how narrow the menu may get when larger text needs the room.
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
        return theme.textWidth(min(280, max(hasDetails ? 228 : 156, base)))
    }

    var body: some View {
        Button {
            guard !disabled else { return }
            withAnimation(theme.fastAnimation) {
                isOpen.toggle()
            }
        } label: {
            StateTheme(isEnabled: !disabled) { theme in
                let looksOff = disabled && !theme.fadesDisabledControls
                HStack(spacing: 6) {
                    if let icon {
                        Image(systemName: icon)
                            .font(theme.iconFont(11, weight: .medium))
                            .foregroundStyle(looksOff ? theme.textMuted : (isOpen ? theme.accent : theme.textSecondary))
                    }
                    Text(selectedLabel)
                        .font(theme.bodyFont(12.5, weight: .medium))
                        .foregroundStyle(looksOff ? theme.textMuted : theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if width != nil {
                        Spacer(minLength: 4)
                    }
                    Image(systemName: "chevron.down")
                        .font(theme.iconFont(9.5, weight: .semibold))
                        .foregroundStyle(isOpen ? theme.accent : theme.textMuted)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .animation(theme.fastAnimation, value: isOpen)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .frame(minWidth: theme.enlargesText ? minWidth ?? width.map(theme.menuWidth) : width.map(theme.menuWidth) ?? minWidth, maxWidth: (width ?? maxWidth).map(theme.menuWidth))
                .background(
                    ThemeCorners(theme.inputRadius)
                        .fill(theme.rowFill(looksOff ? theme.surface : (theme.isDark ? theme.elevated : theme.surface)))
                )
                .overlay(
                    ThemeCorners(theme.inputRadius)
                        .strokeBorder(
                            looksOff
                                ? theme.panelBorder
                                : (isOpen ? theme.accent : (isTriggerHovered ? theme.accent.opacity(theme.isHighContrast ? 0.9 : 0.65) : theme.controlBorder)),
                            lineWidth: isOpen ? theme.stateBorder(1.5) : theme.borderWidth
                        )
                )
                .contentShape(ThemeCorners(theme.inputRadius))
                .opacity(disabled ? theme.disabledOpacity(1) : 1)
            }
        }
        .buttonStyle(.wholeArea)
        .environment(\.controlPress, nil)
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
            .themed(theme, isOverlay: true)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(theme.overlay.surface)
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
            ThemeCorners(theme.radiusMd)
                .fill(theme.surface)
        )
        .overlay(
            ThemeCorners(theme.radiusMd)
                .strokeBorder(theme.borderStrong, lineWidth: theme.borderWidth)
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
    let option: ThemedMenuOption<T>
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            StateTheme(isSelected: isSelected) { theme in
                HStack(spacing: 8) {
                    ThemeCorners(theme.radius(upTo: 1.5))
                        .fill(isSelected ? theme.accent : Color.clear)
                        .frame(width: 2.5, height: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.label)
                            .font(theme.bodyFont(12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected || isHovered ? theme.textPrimary : theme.textSecondary)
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
                        .font(theme.iconFont(10.5, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .opacity(isSelected ? 1 : 0)
                        .frame(width: 14)
                }
                .padding(.leading, 4)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(
                    ThemeCorners(theme.radiusSm)
                        .fill(theme.rowFill(isSelected ? theme.accentSoft : (isHovered ? theme.elevated : Color.clear)))
                )
                .overlay(
                    ThemeCorners(theme.radiusSm)
                        .strokeBorder(
                            isSelected && theme.isHighContrast ? theme.accent : Color.clear,
                            lineWidth: theme.stateBorder(1)
                        )
                )
                .contentShape(ThemeCorners(theme.radiusSm))
            }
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
                    StateTheme(isSelected: active) { theme in
                        Text(opt.label)
                            .font(theme.bodyFont(12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? theme.textPrimary : theme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                ThemeCorners(theme.buttonRadius)
                                    .fill(theme.rowFill(active ? (theme.isDark ? theme.elevated : theme.surface) : Color.clear))
                            )
                            .overlay(
                                ThemeCorners(theme.buttonRadius)
                                    .strokeBorder(active ? theme.accent : Color.clear, lineWidth: theme.selectedBorder)
                            )
                    }
                }
                .buttonStyle(.wholeArea)
            }
        }
        .padding(3)
        .background(
            ThemeCorners(theme.buttonRadius)
                .fill(theme.isDark ? theme.canvas : theme.elevated.opacity(0.8))
        )
        .overlay(
            ThemeCorners(theme.buttonRadius)
                .strokeBorder(theme.panelBorder, lineWidth: theme.borderWidth)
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
        let looksOff = disabled && !theme.fadesDisabledControls
        Button {
            guard !disabled else { return }
            action()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(
                        looksOff
                            ? theme.surface
                            : (isOn ? theme.accent : theme.elevated)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                looksOff
                                    ? theme.panelBorder
                                    : (isOn
                                        ? (theme.isHighContrast ? theme.textPrimary : theme.accent)
                                        : (isHovered ? theme.textSecondary : theme.borderStrong)),
                                lineWidth: theme.isHighContrast ? 1.5 : 1
                            )
                    )

                Circle()
                    .fill(
                        looksOff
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
            .opacity(disabled ? theme.disabledOpacity(1) : 1)
            .contentShape(Capsule(style: .continuous))
            .animation(theme.fastAnimation, value: isOn)
        }
        .buttonStyle(.wholeArea)
        .environment(\.controlPress, nil)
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
                .shadow(color: theme.glow(theme.accent.opacity(theme.isDark ? 0.45 : 0.15)), radius: 10)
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
                    .keptInside(width: 176)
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
                    .font(theme.iconFont(18, weight: .medium))
                    .foregroundStyle(isOn ? theme.textPrimary : theme.textMuted)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .heading(14.5)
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
