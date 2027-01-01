import Foundation
import Observation

/// Local selection belongs to FerroDisk. The reader owns all resolved values and shared files.
@MainActor
@Observable
final class DiskAppearance {
    private static let key = "ferro.themeOverride"
    private let defaults: UserDefaults
    let presets: [UiThemeStyle]
    let current: @MainActor () -> UiThemeStyle
    private let setOverride: @MainActor (String?) -> Void
    private(set) var overrideID: String?

    init(
        defaults: UserDefaults, presets: [UiThemeStyle],
        current: @escaping @MainActor () -> UiThemeStyle,
        setOverride: @escaping @MainActor (String?) -> Void
    ) {
        self.defaults = defaults
        self.presets = presets
        self.current = current
        self.setOverride = setOverride
        let saved = defaults.string(forKey: Self.key)
        overrideID = presets.first { $0.id == saved }?.id
        setOverride(overrideID)
    }

    func select(_ id: String?) {
        if let id {
            guard presets.contains(where: { $0.id == id }) else { return }
            defaults.set(id, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
        overrideID = id
        setOverride(id)
    }
}
