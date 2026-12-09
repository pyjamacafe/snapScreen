import CryptoKit
import Foundation
import SnapScreenCore

enum LaunchPermissionStatus: Equatable {
    case authorized
    case clearedStalePermission
    case notGranted
}

@MainActor
final class PermissionsManager {
    static let shared = PermissionsManager()

    private enum Keys {
        static let lastAuthorizedBinaryHash = "snapScreen.Permissions.LastAuthorizedBinaryHash"
        static let lastAutoResetBinaryHash = "snapScreen.Permissions.LastAutoResetBinaryHash"
        static let pendingPostUpdateCheck = "snapScreen.Permissions.PendingPostUpdateCheck"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// Marks that an in-place app update is about to replace the running bundle so the relaunched
    /// build knows to verify and clear any stale ScreenCapture TCC entry if needed.
    func markPendingPostUpdateCheck() {
        defaults.set(true, forKey: Keys.pendingPostUpdateCheck)
        defaults.synchronize()
    }

    /// Records the current executable fingerprint once Screen Recording permission is confirmed granted.
    func recordAuthorizedIfGranted() {
        guard ScreenCaptureService.hasScreenRecordingPermission else { return }
        defaults.set(currentBinaryFingerprint(), forKey: Keys.lastAuthorizedBinaryHash)
        defaults.set(false, forKey: Keys.pendingPostUpdateCheck)
    }

    /// Checks for stale ad-hoc TCC ScreenCapture entries on launch (after an update or rebuild)
    /// and clears ONLY `ScreenCapture` for `com.snapscreen.app` at most once per binary fingerprint.
    func handleLaunchPermissionCheck() async -> LaunchPermissionStatus {
        let currentHash = currentBinaryFingerprint()

        if ScreenCaptureService.hasScreenRecordingPermission {
            defaults.set(currentHash, forKey: Keys.lastAuthorizedBinaryHash)
            defaults.set(false, forKey: Keys.pendingPostUpdateCheck)
            return .authorized
        }

        let pendingUpdate = defaults.bool(forKey: Keys.pendingPostUpdateCheck)
        let lastAuthorized = defaults.string(forKey: Keys.lastAuthorizedBinaryHash)
        let lastAutoReset = defaults.string(forKey: Keys.lastAutoResetBinaryHash)

        let binaryChangedAfterAuth = (lastAuthorized != nil && lastAuthorized != currentHash)
        let shouldAutoClear = !isSandboxed
            && (pendingUpdate || binaryChangedAfterAuth)
            && lastAutoReset != currentHash

        if shouldAutoClear {
            // Persist guard immediately BEFORE resetting so we never loop if the user declines.
            defaults.set(currentHash, forKey: Keys.lastAutoResetBinaryHash)
            defaults.set(false, forKey: Keys.pendingPostUpdateCheck)
            defaults.synchronize()

            await resetTCCPermissionsOffMainActor()
            ScreenCaptureService.requestScreenRecordingPermission()
            return .clearedStalePermission
        }

        if pendingUpdate {
            defaults.set(false, forKey: Keys.pendingPostUpdateCheck)
        }

        return .notGranted
    }

    /// Manual repair flow: clears ONLY SnapScreen's `ScreenCapture` TCC entry, requests fresh permission,
    /// and opens System Settings → Privacy & Security → Screen & System Audio Recording.
    func resetAndRequestPermissions() async {
        let currentHash = currentBinaryFingerprint()
        defaults.set(currentHash, forKey: Keys.lastAutoResetBinaryHash)
        defaults.set(false, forKey: Keys.pendingPostUpdateCheck)
        defaults.synchronize()

        if !isSandboxed {
            await resetTCCPermissionsOffMainActor()
        }
        ScreenCaptureService.requestScreenRecordingPermission()
        ScreenCaptureService.openScreenRecordingSettings()
    }

    private func resetTCCPermissionsOffMainActor() async {
        let bundleID = UpdateReleaseHelper.bundleIdentifier
        let services = UpdateReleaseHelper.tccServices

        await Task.detached(priority: .userInitiated) {
            for service in services {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                process.arguments = ["reset", service, bundleID]
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
                process.waitUntilExit()
            }
        }.value
    }

    /// Computes a stable SHA-256 fingerprint of the running executable (changes whenever ad-hoc CDHash changes).
    func currentBinaryFingerprint() -> String {
        if let execURL = Bundle.main.executableURL,
           let handle = try? FileHandle(forReadingFrom: execURL) {
            defer { try? handle.close() }
            var hasher = SHA256()
            while true {
                let chunk = try? handle.read(upToCount: 65_536)
                guard let chunk, !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            }
            let digest = hasher.finalize()
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        return AppVersion.current().displayString
    }
}
