import Combine
import FerroUIThemeKit
import Foundation
import Observation

/// Bridges the reader's main-actor publications to Swift Observation. Only the local
/// preset choice belongs to FerroDisk. The reader owns resolution and file watching.
@MainActor
@Observable
final class DiskAppearance {
    private static let key = "ferro.themeOverride"
    private let defaults: UserDefaults
    private let reader: FerroThemeReader?
    @ObservationIgnored private var observations = Set<AnyCancellable>()

    private(set) var current = UiThemeStyle()
    private(set) var lastError: FerroThemeError?
    /// Why FerroDisk ignores the theme's style file, in words for Settings. The theme itself still works.
    private(set) var styleProblem: String?
    private(set) var overrideID: String?

    // Preview each preset in its own mode even when macOS requests higher contrast.
    static let presets: [UiThemeStyle] = FerroThemeResolver.builtInIDs.compactMap { id in
        guard let snapshot = try? FerroThemeResolver.shared.resolve(
            preferences: preferences(for: id), system: FerroThemeSystem(isDark: true)
        ) else { return nil }
        return UiThemeStyle(from: snapshot)
    }

    private static func preferences(for id: String) -> FerroThemePreferences {
        let mode: FerroThemePreferences.Mode = switch id {
        case "ferro-light", "paper", "cobalt-light": .light
        case "high-contrast": .highContrast
        default: .dark
        }
        return FerroThemePreferences(theme: id, mode: mode)
    }

    init(defaults: UserDefaults, home: URL? = nil) {
        self.defaults = defaults
        let saved = defaults.string(forKey: Self.key)
        let id = saved == "helms" ? "cobalt" : saved
        let choice = id.flatMap { FerroThemeResolver.builtInIDs.contains($0) ? $0 : nil }
        overrideID = choice
        do {
            reader = try FerroThemeReader(home: home, override: choice.map(Self.preferences(for:)))
        } catch {
            reader = nil
            lastError = .engineUnavailable
            return
        }
        reader?.$snapshot.sink { [weak self] snapshot in
            self?.current = UiThemeStyle(from: snapshot)
            self?.styleProblem = Self.problem(with: snapshot.style)
        }.store(in: &observations)
        reader?.$lastError.sink { [weak self] error in
            self?.lastError = error
        }.store(in: &observations)
    }

    private static func problem(with style: FerroThemeStyle?) -> String? {
        guard let style else { return nil }
        let summary: String
        switch style.status {
        case .none, .applied: return nil
        case .mismatch: summary = "FerroDisk ignores the theme’s style file, because it is for another theme or version."
        case .invalid: summary = "The theme’s style file can’t be used, so FerroDisk draws the theme without it."
        case .contrastFailed: summary = "FerroDisk ignores the theme’s style file, because some text would be hard to read."
        }
        return style.reason.isEmpty ? summary : "\(summary) Details: \(style.reason)."
    }

    func select(_ id: String?) {
        guard let reader else { return }
        if let id {
            guard FerroThemeResolver.builtInIDs.contains(id) else { return }
            defaults.set(id, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
        overrideID = id
        reader.override = id.map(Self.preferences(for:))
    }
}
