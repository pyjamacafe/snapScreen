import AppKit
import Foundation
import SnapScreenCore

if CommandLine.arguments.contains("--version") || CommandLine.arguments.contains("-v") {
    print("SnapScreen \(AppVersion.current().displayString)")
    exit(0)
}

@MainActor
private func runApplication() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}

runApplication()
