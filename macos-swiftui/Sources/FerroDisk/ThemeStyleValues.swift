import FerroUIThemeKit
import SwiftUI

/// The values that a theme's optional style file sets. Each one is nil when the file leaves it out,
/// and then FerroDisk keeps its own look. Everything that reads the style file goes through here.
struct ThemeStyleValues: Sendable, Equatable {
    /// Text and its background come as a pair, because the engine checks that they can be read together.
    struct Selection: Sendable, Equatable {
        let fill: Color
        let text: Color
    }

    struct Shadow: Sendable, Equatable {
        let color: Color
        let strength: Double
    }

    var shadow: Shadow?
    var overlayBg: Color?
    var overlayBorder: Color?
    var radiusMd: CGFloat?
    var radiusLg: CGFloat?
    var borderWidth: CGFloat?
    var focusRingWidth: CGFloat?
    var bodySize: CGFloat?
    var captionSize: CGFloat?
    var codeSize: CGFloat?
    var headingSize: CGFloat?
    /// Font weights as in CSS, from 100 to 900.
    var headingWeight: Int?
    var labelWeight: Int?
    /// Line heights as a multiple of the font size.
    var bodyLineHeight: CGFloat?
    var headingLineHeight: CGFloat?
    /// Space between letters as a multiple of the font size.
    var headingTracking: CGFloat?
    /// Line width of icons. The usual width is 1.5.
    var iconStroke: Double?
    var disabledOpacity: Double?
    var pressScale: Double?
    var motionCurve: MotionCurve?
    var hoverBg: Color?
    var pressedBg: Color?
    var selection: Selection?
    var link: Color?
    /// From the lowest to the highest amount.
    var chartLevels: [Color]?

    init() {}

    init(_ style: FerroThemeStyle?) {
        guard let style, style.status == .applied else { return }
        let tokens = style.tokens
        func color(_ key: FerroThemeStyleTokens.Key, _ hex: String) -> Color? {
            style.sets(key) ? Color(ferroHex: hex) : nil
        }
        func size(_ key: FerroThemeStyleTokens.Key, _ value: Int, per unit: CGFloat = 1) -> CGFloat? {
            style.sets(key) ? CGFloat(value) / unit : nil
        }
        func setsAny(_ keys: FerroThemeStyleTokens.Key...) -> Bool { keys.contains(where: style.sets) }

        if setsAny(.shadowColor, .shadowStrength) {
            shadow = Shadow(color: Color(ferroHex: tokens.shadowColor), strength: Double(tokens.shadowStrength) / 100)
        }
        overlayBg = color(.overlayBg, tokens.overlayBg)
        overlayBorder = color(.overlayBorder, tokens.overlayBorder)
        radiusMd = size(.radiusMd, tokens.radiusMd)
        radiusLg = size(.radiusLg, tokens.radiusLg)
        borderWidth = size(.borderWidthPx, tokens.borderWidthPx)
        focusRingWidth = size(.focusRingWidthPx, tokens.focusRingWidthPx)
        bodySize = size(.bodySizePx, tokens.bodySizePx)
        captionSize = size(.captionSizePx, tokens.captionSizePx)
        codeSize = size(.codeSizePx, tokens.codeSizePx)
        headingSize = size(.headingSizePx, tokens.headingSizePx)
        headingWeight = style.sets(.headingWeight) ? tokens.headingWeight : nil
        labelWeight = style.sets(.labelWeight) ? tokens.labelWeight : nil
        bodyLineHeight = size(.bodyLineHeightPercent, tokens.bodyLineHeightPercent, per: 100)
        headingLineHeight = size(.headingLineHeightPercent, tokens.headingLineHeightPercent, per: 100)
        if style.sets(.headingTracking) {
            // The same steps as the engine's CSS.
            headingTracking = switch tokens.headingTracking {
            case .tight: -0.02
            case .normal: 0
            case .wide: 0.04
            }
        }
        iconStroke = size(.iconStrokePercent, tokens.iconStrokePercent, per: 100).map(Double.init)
        disabledOpacity = size(.disabledOpacityPercent, tokens.disabledOpacityPercent, per: 100).map(Double.init)
        pressScale = size(.pressScalePercent, tokens.pressScalePercent, per: 100).map(Double.init)
        motionCurve = style.sets(.motionEasing) ? MotionCurve(css: tokens.motionEasing) : nil
        hoverBg = color(.hoverBg, tokens.hoverBg)
        pressedBg = color(.pressedBg, tokens.pressedBg)
        if setsAny(.selectedBg, .selectedFg) {
            selection = Selection(fill: Color(ferroHex: tokens.selectedBg), text: Color(ferroHex: tokens.selectedFg))
        }
        link = color(.link, tokens.link)
        if setsAny(.chartSequential1, .chartSequential2, .chartSequential3, .chartSequential4, .chartSequential5) {
            chartLevels = [
                tokens.chartSequential1, tokens.chartSequential2, tokens.chartSequential3,
                tokens.chartSequential4, tokens.chartSequential5,
            ].map { Color(ferroHex: $0) }
        }
    }
}

/// The two control points of a CSS `cubic-bezier`.
struct MotionCurve: Sendable, Equatable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    init(x1: Double, y1: Double, x2: Double, y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    /// Nil for steps and for text that is not a timing function.
    init?(css: String) {
        let text = css.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "linear": self.init(x1: 0, y1: 0, x2: 1, y2: 1)
        case "ease": self.init(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
        case "ease-in": self.init(x1: 0.42, y1: 0, x2: 1, y2: 1)
        case "ease-out": self.init(x1: 0, y1: 0, x2: 0.58, y2: 1)
        case "ease-in-out": self.init(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        default:
            guard text.hasPrefix("cubic-bezier("), text.hasSuffix(")") else { return nil }
            let parts = text.dropFirst(13).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            let values = parts.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, values.count == 4, values.allSatisfy(\.isFinite),
                  (0...1).contains(values[0]), (0...1).contains(values[2]) else { return nil }
            self.init(x1: values[0], y1: values[1], x2: values[2], y2: values[3])
        }
    }

    func animation(duration: TimeInterval) -> Animation { .timingCurve(x1, y1, x2, y2, duration: duration) }
}

struct ThemeShadow: Sendable, Equatable {
    enum Level: CaseIterable, Sendable { case control, panel, tooltip, floating }

    let color: Color
    let radius: CGFloat
    let y: CGFloat
}

/// What the pointer or the keyboard does with a row or button.
enum ControlState: Sendable { case normal, hovered, pressed, selected }

enum TextBoxKind: Sendable {
    /// A form field takes the theme's focus ring while typing.
    case field
    /// A search or prompt box keeps a gray outline, as in Ferro UI.
    case search
}

enum ThemeContrast {
    /// The WCAG contrast ratio of two opaque colors, from 1 to 21.
    static func ratio(_ first: Color, _ second: Color) -> Double {
        let levels = [luminance(first), luminance(second)].sorted()
        return (levels[1] + 0.05) / (levels[0] + 0.05)
    }

    private static func luminance(_ color: Color) -> Double {
        let parts = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(parts.linearRed) + 0.7152 * Double(parts.linearGreen) + 0.0722 * Double(parts.linearBlue)
    }
}
