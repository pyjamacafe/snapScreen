import Foundation

@MainActor
final class Preferences {
    static let shared = Preferences()

    private enum Keys {
        static let playCaptureSound = "snapScreen.playCaptureSound"
        static let showCopyToast = "snapScreen.showCopyToast"
        static let hideMenubarIcon = "snapScreen.hideMenubarIcon"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.playCaptureSound: true,
            Keys.showCopyToast: true,
            Keys.hideMenubarIcon: false
        ])
    }

    var playCaptureSound: Bool {
        get { defaults.bool(forKey: Keys.playCaptureSound) }
        set { defaults.set(newValue, forKey: Keys.playCaptureSound) }
    }

    var showCopyToast: Bool {
        get { defaults.bool(forKey: Keys.showCopyToast) }
        set { defaults.set(newValue, forKey: Keys.showCopyToast) }
    }

    var hideMenubarIcon: Bool {
        get { defaults.bool(forKey: Keys.hideMenubarIcon) }
        set { defaults.set(newValue, forKey: Keys.hideMenubarIcon) }
    }
}
