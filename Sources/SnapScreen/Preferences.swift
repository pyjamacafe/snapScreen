import Foundation

@MainActor
final class Preferences {
    static let shared = Preferences()

    private enum Keys {
        static let playCaptureSound = "snapScreen.playCaptureSound"
        static let hideMenubarIcon = "snapScreen.hideMenubarIcon"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.playCaptureSound: true,
            Keys.hideMenubarIcon: false
        ])
    }

    var playCaptureSound: Bool {
        get { defaults.bool(forKey: Keys.playCaptureSound) }
        set { defaults.set(newValue, forKey: Keys.playCaptureSound) }
    }

    var hideMenubarIcon: Bool {
        get { defaults.bool(forKey: Keys.hideMenubarIcon) }
        set { defaults.set(newValue, forKey: Keys.hideMenubarIcon) }
    }
}
